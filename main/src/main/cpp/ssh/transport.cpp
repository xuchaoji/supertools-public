#include "transport.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <pthread.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
#include <libssh2.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>

namespace sshterm {
namespace {
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;
using Deadline = Clock::time_point;
constexpr size_t INPUT_LIMIT = 256 * 1024;
constexpr size_t MAX_OUTPUT = 1024 * 1024;
constexpr size_t MAX_EVENTS = 512;
constexpr int KEEPALIVE_SECONDS = 20;
constexpr int AGAIN = LIBSSH2_ERROR_EAGAIN;
struct Cancelled {};

// Only count scheduled time for live-channel operations. A mobile app may be
// frozen in poll() and resume long after its original deadline. Do not extend
// the connect, fingerprint or authentication windows in this way.
struct LiveBudget {
    Deadline last = Clock::now();
    Deadline end = last + 20s;
    Deadline deadline(bool live)
    {
        auto now = Clock::now();
        if (live && now - last > 2s) end += now - last - 2s;
        last = now;
        return end;
    }
};

// Track boundaries, not terminal contents. Never resume at a continuation
// byte, CSI parameter or inside OSC/DCS/APC/PM/SOS payload. The consumer
// must also reset its parser on the truncated event before accepting data.
struct Boundary {
    enum State { Ground, Escape, Intermediate, CSI, OSC, String, StringEscape } state = Ground;
    unsigned remaining = 0;
    bool c1 = false;
    bool safe() const { return remaining == 0 && state == Ground; }

    void accept(unsigned char ch)
    {
        if (remaining && (ch & 0xc0) == 0x80) {
            --remaining;
            if (!c1 || ch >= 0xa0) return;
        } else {
            c1 = ch == 0xc2;
            remaining = ch >= 0xc2 && ch <= 0xdf ? 1 : ch >= 0xe0 && ch <= 0xef ? 2 :
                ch >= 0xf0 && ch <= 0xf4 ? 3 : 0;
            if (ch >= 0x80) return;
        }
        if (ch == 0x18 || ch == 0x1a || ch == 0x9c) state = Ground;
        else if (state == OSC || state == String) {
            if (ch == 0x1b) state = StringEscape;
            else if (ch == 7 && state == OSC) state = Ground;
        } else if (ch == 0x1b) state = Escape;
        else if (ch == 0x9b) state = CSI;
        else if (ch == 0x9d) state = OSC;
        else if (ch == 0x90 || ch == 0x98 || ch == 0x9e || ch == 0x9f) state = String;
        else if (state == Escape || state == StringEscape) {
            if (ch == '[') state = CSI;
            else if (ch == ']') state = OSC;
            else if (ch == 'P' || ch == 'X' || ch == '^' || ch == '_') state = String;
            else if (ch >= 0x20 && ch <= 0x2f) state = Intermediate;
            else if (ch >= 0x30 && ch <= 0x7e) state = Ground;
        } else if (state == Intermediate && ch >= 0x30 && ch <= 0x7e) state = Ground;
        else if (state == CSI && ch >= 0x40 && ch <= 0x7e) state = Ground;
    }
};

std::string encode(const char *bytes, int length)
{
    std::string out(4 * ((length + 2) / 3) + 1, '\0');
    int n = EVP_EncodeBlock(reinterpret_cast<unsigned char *>(out.data()),
        reinterpret_cast<const unsigned char *>(bytes), length);
    if (n < 0) throw "SSH 编码失败";
    out.resize(n);
    return out;
}

bool writable(int fd, int timeout)
{
    pollfd p{fd, POLLOUT, 0};
    int rc = ::poll(&p, 1, timeout);
    if (rc < 0 && errno != EINTR) throw "SSH 连接失败";
    return rc > 0;
}
} // namespace

Buffer::~Buffer()
{
    if (!bytes.empty()) OPENSSL_cleanse(bytes.data(), bytes.size());
}

void Connection::start(std::string host, int port)
{
    thread = std::thread(&Connection::run, this, std::move(host), port);
}

Connection::~Connection()
{
    cancel();
    if (thread.joinable()) thread.join();
}

void Connection::cancel()
{
    {
        std::lock_guard<std::mutex> lock(mutex);
        stop.store(true);
    }
    changed.notify_all();
}

bool Connection::authenticate(std::unique_ptr<Credentials> value)
{
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::AwaitApproval) return false;
    phase = Phase::Authenticating;
    credentials = std::move(value);
    changed.notify_one();
    return true;
}

bool Connection::enqueue(std::unique_ptr<Buffer> input)
{
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::Ready || inputs.size() >= 2048 || input->size() > INPUT_LIMIT - inputBytes) {
        return false;
    }
    if (input->size()) {
        inputs.push_back(std::move(input));
        inputBytes += inputs.back()->size();
    }
    return true;
}

void Connection::resize(int cols, int rows)
{
    std::lock_guard<std::mutex> lock(mutex);
    dimensions = {cols, rows};
}

void Connection::emit(const char *type, std::string data, bool restartable)
{
    std::lock_guard<std::mutex> lock(mutex);
    if (stop) throw Cancelled{};
    if (!std::strcmp(type, "ready")) phase = Phase::Ready;
    if (!std::strcmp(type, "data")) {
        // Keep reading the socket even if the UI is suspended. Control events
        // precede the data run; error and closed are appended after it ends.
        if (events.size() >= MAX_EVENTS || eventBytes + data.size() > MAX_OUTPUT) {
            size_t first = 0;
            while (first < events.size() && events[first].type != "data") ++first;
            size_t keep = first;
            while (keep < events.size() && (events.size() - keep > MAX_EVENTS / 2 ||
                eventBytes > MAX_OUTPUT / 2 || !events[keep].restartable)) {
                eventBytes -= events[keep++].data.size();
            }
            events.erase(events.begin() + first, events.begin() + keep);
            if (!first || events[first - 1].type != "truncated") {
                events.insert(events.begin() + first, Event{"truncated", ""});
            }
            if (events.back().type == "truncated") discardContinuation = true;
        }
        if (discardContinuation && !restartable) return;
        discardContinuation = false;
    }
    events.push_back({type, std::move(data), restartable});
    eventBytes += events.back().data.size();
}

std::string Connection::pollEvent()
{
    std::lock_guard<std::mutex> lock(mutex);
    if (events.empty()) return {};
    auto &event = events.front();
    // Only fixed literals and base64 are emitted. Never interpolate remote
    // errors, hostnames or credentials into JSON.
    auto result = "{\"type\":\"" + event.type + "\",\"data\":\"" + event.data + "\"}";
    if (event.type == "fingerprint" && phase == Phase::Connecting) phase = Phase::AwaitApproval;
    eventBytes -= event.data.size();
    events.pop_front();
    changed.notify_one();
    return result;
}

class Worker {
public:
    explicit Worker(Connection &connection) : owner(connection) {}
    ~Worker()
    {
        // Abort the socket before freeing channels. This also makes incomplete
        // nonblocking operations finish without waiting for remote replies.
        if (fd >= 0) shutdown(fd, SHUT_RDWR);
        if (session) {
            libssh2_session_set_blocking(session, 1);
            libssh2_session_set_timeout(session, 500);
            libssh2_session_free(session); // also owns channel
        }
        if (fd >= 0) ::close(fd);
    }

    void execute(const std::string &host, int port)
    {
        sigset_t mask;
        sigemptyset(&mask);
        sigaddset(&mask, SIGPIPE);
        if (pthread_sigmask(SIG_BLOCK, &mask, nullptr)) throw "SSH 线程初始化失败";
        static const int init = libssh2_init(0);
        if (init || !(session = libssh2_session_init())) throw "SSH 初始化失败";
        libssh2_session_flag(session, LIBSSH2_FLAG_SIGPIPE, 0);
        libssh2_session_set_blocking(session, 0);
        connectTo(host, port);
        retry([&] { return libssh2_session_handshake(session, fd); }, "SSH 握手失败");
        const char *hash = libssh2_hostkey_hash(session, LIBSSH2_HOSTKEY_HASH_SHA256);
        if (!hash) throw "无法读取 SSH 主机指纹";
        auto fingerprint = encode(hash, 32);
        while (!fingerprint.empty() && fingerprint.back() == '=') fingerprint.pop_back();
        owner.emit("fingerprint", "SHA256:" + fingerprint);
        authenticate();
        openShell();
        pump();
    }

private:
    Connection &owner;
    int fd = -1;
    LIBSSH2_SESSION *session = nullptr;
    LIBSSH2_CHANNEL *channel = nullptr;
    std::pair<int, int> current;

    void check(Deadline end)
    {
        if (owner.stop) throw Cancelled{};
        if (Clock::now() >= end) throw "SSH 操作超时";
    }

    void connectTo(const std::string &host, int port)
    {
        auto end = Clock::now() + 15s;
        addrinfo hints{};
        hints.ai_family = AF_UNSPEC;
        hints.ai_socktype = SOCK_STREAM;
        hints.ai_flags = AI_NUMERICSERV;
        addrinfo *list = nullptr;
        if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &list)) throw "主机地址解析失败";
        std::unique_ptr<addrinfo, decltype(&freeaddrinfo)> guard(list, freeaddrinfo);
        for (auto *addr = list; addr; addr = addr->ai_next) {
            check(end);
            fd = socket(addr->ai_family, addr->ai_socktype | SOCK_CLOEXEC | SOCK_NONBLOCK, addr->ai_protocol);
            if (fd < 0) continue;
            int yes = 1;
            setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &yes, sizeof(yes));
            setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
#if defined(TCP_KEEPIDLE) && defined(TCP_KEEPINTVL) && defined(TCP_KEEPCNT)
            int idle = 45, interval = 15, count = 5;
            setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE, &idle, sizeof(idle));
            setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &interval, sizeof(interval));
            setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &count, sizeof(count));
#endif
            if (::connect(fd, addr->ai_addr, addr->ai_addrlen) == 0) return;
            if (errno == EINPROGRESS) {
                auto attempt = addr->ai_next ? std::min(end, Clock::now() + 5s) : end;
                while (Clock::now() < attempt) {
                    check(end);
                    if (!writable(fd, 50)) continue;
                    int error = 0;
                    socklen_t size = sizeof(error);
                    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 && !error) return;
                    break;
                }
            }
            ::close(fd);
            fd = -1;
        }
        throw "无法连接 SSH 主机";
    }

    void waitSocket(int delay = 50)
    {
        int directions = libssh2_session_block_directions(session);
        pollfd p{fd, POLLIN, 0};
        if (directions & LIBSSH2_SESSION_BLOCK_OUTBOUND) p.events |= POLLOUT;
        int rc = ::poll(&p, 1, delay);
        if ((rc < 0 && errno != EINTR) || (rc > 0 && (p.revents & (POLLERR | POLLNVAL)))) {
            throw "SSH 连接中断";
        }
    }

    template<class Fn> void retry(Fn operation, const char *error, bool live = false)
    {
        LiveBudget budget;
        for (;;) {
            check(budget.deadline(live));
            auto rc = operation();
            if (rc == 0) return;
            if (rc != AGAIN) throw error;
            waitSocket();
        }
    }

    void authenticate()
    {
        std::unique_ptr<Credentials> secrets;
        {
            std::unique_lock<std::mutex> lock(owner.mutex);
            if (!owner.changed.wait_for(lock, 120s, [&] { return owner.stop || owner.credentials; })) {
                throw "等待确认主机指纹超时";
            }
            if (owner.stop) throw Cancelled{};
            secrets = std::move(owner.credentials);
        }
        auto &c = *secrets;
        retry([&] {
            if (c.key.size()) {
                return libssh2_userauth_publickey_frommemory(session, c.user.data(), c.user.size(),
                    nullptr, 0, c.key.data(), c.key.size(), c.password.data());
            }
            return libssh2_userauth_password_ex(session, c.user.data(), static_cast<unsigned>(c.user.size()),
                c.password.data(), static_cast<unsigned>(c.password.size()), nullptr);
        }, c.key.size() ? "SSH 私钥认证失败，请检查私钥、口令和用户名" : "SSH 密码认证失败");
    }

    std::pair<int, int> size()
    {
        std::lock_guard<std::mutex> lock(owner.mutex);
        return owner.dimensions;
    }

    void openShell()
    {
        retry([&] {
            channel = libssh2_channel_open_session(session);
            return channel ? 0 : libssh2_session_last_errno(session);
        }, "SSH 通道打开失败");
        if (!channel) throw "SSH 通道打开失败";
        retry([&] { return libssh2_channel_handle_extended_data2(channel, LIBSSH2_CHANNEL_EXTENDED_DATA_MERGE); },
            "SSH 无法合并终端输出");
        current = size();
        retry([&] { return libssh2_channel_request_pty_ex(channel, "xterm-256color", 14, nullptr, 0,
            current.first, current.second, 0, 0); }, "SSH 服务器拒绝 PTY");
        retry([&] { return libssh2_channel_shell(channel); }, "SSH 服务器拒绝 Shell");
        libssh2_keepalive_config(session, 1, KEEPALIVE_SECONDS);
        owner.emit("ready");
    }

    bool writeInput()
    {
        std::unique_ptr<Buffer> input;
        {
            std::lock_guard<std::mutex> lock(owner.mutex);
            if (owner.inputs.empty()) return false;
            input = std::move(owner.inputs.front());
            owner.inputs.pop_front();
            owner.inputBytes -= input->size();
        }
        size_t offset = 0;
        LiveBudget budget;
        while (offset < input->size()) {
            check(budget.deadline(true));
            // On EAGAIN libssh2 requires exactly the same pointer and length.
            auto n = libssh2_channel_write(channel, input->data() + offset, input->size() - offset);
            if (n > 0) offset += static_cast<size_t>(n);
            else if (n == AGAIN || !n) waitSocket();
            else throw "SSH 写入失败";
        }
        return true;
    }

    void pump()
    {
        auto nextPing = Clock::now() + std::chrono::seconds(KEEPALIVE_SECONDS);
        Boundary boundary;
        char buffer[16384];
        while (!owner.stop) {
            auto target = size();
            if (target != current) {
                retry([&] { return libssh2_channel_request_pty_size(channel, target.first, target.second); },
                    "SSH 终端尺寸调整失败", true);
                current = target;
            }
            if (Clock::now() >= nextPing) {
                int seconds = 0;
                retry([&] { return libssh2_keepalive_send(session, &seconds); }, "SSH 保活失败", true);
                nextPing = Clock::now() + std::chrono::seconds(std::clamp(seconds, 1, KEEPALIVE_SECONDS));
            }
            bool sent = writeInput();
            auto n = libssh2_channel_read(channel, buffer, sizeof(buffer));
            if (n > 0) {
                // Split a leading continuation from the first safe suffix,
                // keeping normal foreground playback byte-for-byte intact.
                int pos = 0;
                while (pos < n && !boundary.safe()) boundary.accept(buffer[pos++]);
                if (pos) owner.emit("data", encode(buffer, pos), false);
                if (pos < n) {
                    owner.emit("data", encode(buffer + pos, static_cast<int>(n) - pos));
                    for (; pos < n; ++pos) boundary.accept(buffer[pos]);
                }
                continue;
            }
            if (libssh2_channel_eof(channel)) return;
            if (n < 0 && n != AGAIN) throw "SSH 连接中断";
            if (!sent) waitSocket(25);
        }
    }
};

void Connection::run(const std::string &host, int port)
{
    const char *error = nullptr;
    try {
        Worker(*this).execute(host, port);
    } catch (const Cancelled &) {
    } catch (const char *message) {
        error = message;
    } catch (...) {
        error = "SSH 内部错误";
    }
    std::lock_guard<std::mutex> lock(mutex);
    phase = Phase::Closed;
    credentials.reset();
    inputs.clear();
    if (stop) {
        events.clear();
        eventBytes = 0;
    }
    if (error && !stop) {
        events.push_back({"error", error});
        eventBytes += events.back().data.size();
    }
    events.push_back({"closed", ""});
    done.store(true);
}
} // namespace sshterm
