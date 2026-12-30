#include "transport.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <pthread.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <libssh2.h>
#include <libssh2_sftp.h>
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
struct FileError { const char *message; };
constexpr off_t FILE_LIMIT = 128 * 1024 * 1024;

// Reject invalid UTF-8 rather than letting replacement characters point to
// another file when the JSON goes through ArkTS and back.
bool validName(const std::string &name)
{
    if (name.empty() || name.size() > 255 || name == "." || name == "..") return false;
    for (size_t i = 0; i < name.size();) {
        unsigned char c = name[i++];
        if (c < 32 || c == 127 || c == '/' || c == '\\') return false;
        if (c < 128) continue;
        if (c < 0xc2 || c > 0xf4 || i == name.size()) return false;
        unsigned char next = name[i];
        if ((c == 0xe0 && next < 0xa0) || (c == 0xed && next >= 0xa0) ||
            (c == 0xf0 && next < 0x90) || (c == 0xf4 && next >= 0x90) ||
            (c == 0xc2 && next < 0xa0)) return false;
        for (int n = c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3; n; --n) {
            if (i == name.size() || (name[i++] & 0xc0) != 0x80) return false;
        }
    }
    return true;
}

bool validPath(const std::string &path)
{
    if (path.empty() || path.size() > 4096 || path.front() != '/') return false;
    if (path == "/") return true;
    for (size_t i = 1;;) {
        auto end = path.find('/', i);
        if (!validName(path.substr(i, end - i))) return false;
        if (end == std::string::npos) return true;
        i = end + 1;
    }
}

// Only for validated paths/names and fixed error strings.
std::string quotedText(const std::string &text)
{
    std::string out = "\"";
    for (char c : text) {
        if (c == '"' || c == '\\') out += '\\';
        out += c;
    }
    return out + '"';
}

std::string fileReply(const char *error, const std::string &path = {}, const std::string &entries = {})
{
    return "{\"error\":" + quotedText(error) + ",\"path\":" + quotedText(path) + ",\"entries\":[" + entries + "]}";
}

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

Connection::Request::~Request()
{
    if (fd >= 0) ::close(fd);
}

bool Connection::sftp(std::string op, std::string path, int fd)
{
    bool transfer = op == "upload" || op == "download";
    if (!transfer && op != "list" && op != "mkdir") return false;
    if (!(op == "list" && path == ".") && !validPath(path)) return false;
    if (op != "list" && path == "/") return false;
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::Ready || transferring || !result.empty()) return false;
    auto request = std::make_unique<Request>();
    request->op = std::move(op);
    request->path = std::move(path);
    if (transfer && (request->fd = fcntl(fd, F_DUPFD_CLOEXEC, 0)) < 0) return false;
    pending = std::move(request);
    transferring = true;
    return true;
}

std::string Connection::sftpPoll()
{
    std::lock_guard<std::mutex> lock(mutex);
    if (!result.empty()) return std::exchange(result, {});
    if (stop || phase == Phase::Closed) return fileReply("SSH 连接已关闭");
    return {};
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

bool Connection::answer(int id, std::unique_ptr<Buffer> value)
{
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::Challenge || id != challengeId || !value || value->size() > 4096) return false;
    phase = Phase::Authenticating;
    response = std::move(value);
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
    // The only arbitrary server text on this path is a bounded prompt. Escape
    // it as JSON, never interpret it as terminal output or an error message.
    auto result = "{\"type\":\"" + event.type + "\",\"data\":\"";
    if (event.type == "challenge") {
        for (unsigned char ch : event.data) {
            if (ch == '\n') result += "\\n";
            else {
                if (ch == '"' || ch == '\\') result += '\\';
                result += ch < 32 ? ' ' : static_cast<char>(ch);
            }
        }
        result += "\",\"challengeId\":" + std::to_string(challengeId) + ",\"echo\":" + (echo ? "true}" : "false}");
        phase = Phase::Challenge;
    } else {
        result += event.data + "\"}";
    }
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
            if (handle) libssh2_sftp_close_handle(handle);
            if (files) libssh2_sftp_shutdown(files);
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
        if (init || !(session = libssh2_session_init_ex(nullptr, nullptr, nullptr, this))) throw "SSH 初始化失败";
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
    LIBSSH2_SFTP *files = nullptr;
    LIBSSH2_SFTP_HANDLE *handle = nullptr;
    Deadline transferEnd{};
    std::pair<int, int> current;
    Deadline interactiveEnd{};
    const char *interactiveError = nullptr;
    int rounds = 0;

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

    void ask(std::string text, bool echo, LIBSSH2_USERAUTH_KBDINT_RESPONSE &out)
    {
        std::unique_lock<std::mutex> lock(owner.mutex);
        check(interactiveEnd);
        if (++owner.challengeId > 16) throw "SSH 交互认证问题过多";
        owner.echo = echo;
        owner.events.push_back({"challenge", std::move(text)});
        owner.eventBytes += owner.events.back().data.size();
        owner.changed.wait_until(lock, interactiveEnd, [&] { return owner.stop || owner.response; });
        if (owner.stop) throw Cancelled{};
        if (!owner.response || Clock::now() >= interactiveEnd) throw "SSH 交互认证超时";
        auto answer = std::move(owner.response);
        lock.unlock();
        // libssh2 takes ownership and frees this with its default allocator.
        out.text = static_cast<char *>(std::malloc(answer->size() + 1));
        if (!out.text) throw "SSH 交互认证内存不足";
        out.length = static_cast<unsigned>(answer->size());
        std::memcpy(out.text, answer->data(), out.length + 1);
    }

    static LIBSSH2_USERAUTH_KBDINT_RESPONSE_FUNC(onChallenge) noexcept
    {
        auto &worker = *static_cast<Worker *>(*abstract);
        try {
            worker.check(worker.interactiveEnd);
            if (++worker.rounds > 16 || num_prompts > 16 || name_len < 0 || name_len > 1024 ||
                instruction_len < 0 || instruction_len > 4096) throw "SSH 交互认证请求过大";
            std::string prefix;
            if (name_len) prefix.append(name, name_len).push_back('\n');
            if (instruction_len) prefix.append(instruction, instruction_len).push_back('\n');
            for (int i = 0; i < num_prompts; ++i) {
                if (prompts[i].length > 4096) throw "SSH 交互认证提示过长";
                auto text = prefix;
                if (prompts[i].length) text.append(reinterpret_cast<const char *>(prompts[i].text), prompts[i].length);
                worker.ask(std::move(text), prompts[i].echo != 0, responses[i]);
            }
            return;
        } catch (const char *error) {
            worker.interactiveError = error;
        } catch (...) {
            worker.interactiveError = "SSH 交互认证中止";
        }
        // The C callback cannot return a failure code. Never send a partial
        // batch (or empty answers) when cancelled, expired or malformed.
        shutdown(worker.fd, SHUT_RDWR);
        for (int i = 0; i < num_prompts; ++i) {
            if (responses[i].text) OPENSSL_cleanse(responses[i].text, responses[i].length);
            responses[i].length = 0;
        }
    }

    void interactive(const Buffer &user, const char *error)
    {
        auto length = static_cast<unsigned>(user.size());
        const char *methods = nullptr;
        retry([&] {
            methods = libssh2_userauth_list(session, user.data(), length);
            return methods ? 0 : libssh2_session_last_errno(session);
        }, error);
        if (!methods || ("," + std::string(methods) + ",").find(",keyboard-interactive,") == std::string::npos) {
            throw error;
        }
        interactiveEnd = Clock::now() + 120s;
        for (;;) {
            check(interactiveEnd);
            int rc = libssh2_userauth_keyboard_interactive_ex(session, user.data(), length, onChallenge);
            if (interactiveError) throw interactiveError;
            check(interactiveEnd);
            if (rc == 0) return;
            if (rc != AGAIN) throw "SSH 交互认证失败";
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
        Buffer user;
        user.bytes.swap(secrets->user.bytes);
        if (!secrets->key.size() && !secrets->password.size()) {
            secrets.reset();
            return interactive(user, "SSH 服务器不支持交互认证");
        }
        auto &c = *secrets;
        const char *error = c.key.size() ? "SSH 私钥认证失败，请检查私钥、口令和用户名" : "SSH 密码认证失败";
        int rc = 0;
        retry([&] {
            if (c.key.size()) {
                rc = libssh2_userauth_publickey_frommemory(session, user.data(), user.size(),
                    nullptr, 0, c.key.data(), c.key.size(), c.password.data());
            } else {
                rc = libssh2_userauth_password_ex(session, user.data(), static_cast<unsigned>(user.size()),
                    c.password.data(), static_cast<unsigned>(c.password.size()), nullptr);
            }
            return rc == AGAIN ? AGAIN : 0;
        }, error);
        secrets.reset();
        if (!rc) return;
        // libssh2 maps partial success to the same codes as rejection. Query
        // the remaining methods once; never reuse a password or key phrase.
        if (rc != LIBSSH2_ERROR_AUTHENTICATION_FAILED && rc != LIBSSH2_ERROR_PUBLICKEY_UNVERIFIED) throw error;
        interactive(user, error);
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

    // Never interleave another libssh2 operation with an unfinished write.
    // Protocol errors are local to the request; abandoning EAGAIN mid-packet
    // on timeout/cancellation instead tears down the whole SSH transport.
    template<class Fn> ssize_t fileCall(Fn fn, const char *error)
    {
        auto end = std::min(transferEnd, Clock::now() + 20s);
        for (;;) {
            if (owner.stop) throw Cancelled{};
            if (Clock::now() >= end) throw "SFTP 操作超时，SSH 连接已关闭";
            ssize_t n = fn();
            if (n >= 0) return n;
            if (n != AGAIN) throw FileError{error};
            waitSocket();
        }
    }

    void openRemote(const std::string &path, int type, unsigned long flags)
    {
        const char *error = flags & LIBSSH2_FXF_WRITE ? "上传失败，文件可能已存在或无写入权限" : "无法打开远程文件或目录";
        fileCall([&] {
            handle = libssh2_sftp_open_ex(files, path.data(), static_cast<unsigned>(path.size()), flags, 0600, type);
            return handle ? 0 : libssh2_session_last_errno(session);
        }, error);
        if (!handle) throw FileError{error};
    }

    std::string listFiles(std::string &path)
    {
        char text[4097];
        auto len = fileCall([&] { return libssh2_sftp_realpath(files, path.c_str(), text, sizeof(text)); },
            "无法解析远程目录");
        std::string resolved(text, len);
        if (!validPath(resolved)) throw FileError{"远程目录路径无效"};
        path = std::move(resolved);
        openRemote(path, LIBSSH2_SFTP_OPENDIR, 0);
        std::string entries;
        size_t visible = 0;
        for (size_t count = 0;; ++count) {
            LIBSSH2_SFTP_ATTRIBUTES attr{};
            auto n = fileCall([&] { return libssh2_sftp_readdir(handle, text, sizeof(text), &attr); },
                "读取远程目录失败");
            if (!n) break;
            if (count >= 2050) throw FileError{"目录项目过多，请选择较小的目录"};
            std::string name(text, n);
            if (!validName(name) || !(attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS)) continue;
            bool dir = LIBSSH2_SFTP_S_ISDIR(attr.permissions);
            if (!dir && !LIBSSH2_SFTP_S_ISREG(attr.permissions)) continue;
            if (++visible > 2048) throw FileError{"目录项目过多，请选择较小的目录"};
            auto bytes = attr.flags & LIBSSH2_SFTP_ATTR_SIZE ? attr.filesize : 0;
            if (!entries.empty()) entries += ',';
            entries += "{\"name\":" + quotedText(name) + ",\"dir\":" + (dir ? "true" : "false") +
                ",\"size\":" + std::to_string(bytes) + "}";
        }
        return entries;
    }

    void transfer(const Connection::Request &request)
    {
        int local = request.fd;
        bool upload = request.op == "upload";
        struct stat info{};
        int mode = fcntl(local, F_GETFL);
        if (mode < 0 || fstat(local, &info) || !S_ISREG(info.st_mode) || info.st_size < 0 ||
            (mode & O_ACCMODE) == (upload ? O_WRONLY : O_RDONLY)) throw FileError{"无法访问本地文件"};
        if (!upload && info.st_size) throw FileError{"本地文件非空，已取消以避免覆盖"};
        if (info.st_size > FILE_LIMIT) throw FileError{"单文件不能超过 128 MiB"};
        const auto &path = request.path;
        off_t expected = info.st_size;
        if (upload) {
            openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL);
        } else {
            LIBSSH2_SFTP_ATTRIBUTES attr{};
            fileCall([&] { return libssh2_sftp_lstat(files, path.c_str(), &attr); }, "无法读取远程文件属性");
            if (!(attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) || !LIBSSH2_SFTP_S_ISREG(attr.permissions) ||
                !(attr.flags & LIBSSH2_SFTP_ATTR_SIZE)) throw FileError{"仅支持下载普通文件"};
            if (attr.filesize > FILE_LIMIT) throw FileError{"单文件不能超过 128 MiB"};
            expected = static_cast<off_t>(attr.filesize);
            openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
        }
        std::vector<char> block(32768);
        for (off_t pos = 0; pos < expected;) {
            check(transferEnd);
            size_t length = static_cast<size_t>(std::min<off_t>(expected - pos, block.size()));
            ssize_t n = upload ? pread(local, block.data(), length, pos) :
                fileCall([&] { return libssh2_sftp_read(handle, block.data(), length); }, "远程文件读取失败");
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) throw FileError{"文件读取失败或大小已改变"};
            for (ssize_t i = 0; i < n;) {
                check(transferEnd);
                auto written = upload ? fileCall([&] {
                    auto rc = libssh2_sftp_write(handle, block.data() + i, n - i);
                    // A queued packet may have no ACK yet even without EAGAIN.
                    return rc == 0 ? AGAIN : rc;
                }, "远程文件写入失败") : pwrite(local, block.data() + i, n - i, pos + i);
                if (written < 0 && errno == EINTR) continue;
                if (written <= 0) throw FileError{"文件写入失败"};
                i += written;
            }
            pos += n;
        }
        if (!upload && fsync(local)) throw FileError{"保存本地文件失败"};
    }

    void processFiles()
    {
        std::unique_ptr<Connection::Request> request;
        {
            std::lock_guard<std::mutex> lock(owner.mutex);
            if (!owner.pending) return;
            request = std::move(owner.pending);
        }
        transferEnd = Clock::now() + 5min;
        const char *error = "";
        std::string entries;
        auto &path = request->path;
        try {
            const char *unavailable = "服务器未启用 SFTP 或拒绝访问";
            fileCall([&] {
                files = libssh2_sftp_init(session);
                return files ? 0 : libssh2_session_last_errno(session);
            }, unavailable);
            if (!files) throw FileError{unavailable};
            if (request->op == "list") entries = listFiles(path);
            else if (request->op == "mkdir") {
                fileCall([&] { return libssh2_sftp_mkdir(files, path.c_str(), 0700); }, "创建失败，目录可能已存在或无权限");
            } else transfer(*request);
        } catch (FileError e) {
            error = e.message;
        }
        try {
            if (handle) fileCall([&] {
                int rc = libssh2_sftp_close_handle(handle);
                if (rc != AGAIN) handle = nullptr;
                return rc;
            }, "关闭远程文件失败");
        } catch (FileError e) {
            if (!*error) error = e.message;
        }
        if (files) {
            retry([&] {
                int rc = libssh2_sftp_shutdown(files);
                if (rc != AGAIN) files = nullptr;
                return rc;
            }, "SFTP 通道关闭失败");
        }
        auto reply = fileReply(error, path, *error ? std::string() : entries);
        request.reset();
        std::lock_guard<std::mutex> lock(owner.mutex);
        owner.result = std::move(reply);
        owner.transferring = false;
    }

    void pump()
    {
        auto nextPing = Clock::now() + std::chrono::seconds(KEEPALIVE_SECONDS);
        Boundary boundary;
        char buffer[16384];
        while (!owner.stop) {
            processFiles();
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
    pending.reset();
    if (transferring) result = fileReply(error ? error : "SSH 连接已关闭");
    credentials.reset();
    response.reset();
    inputs.clear();
    if (stop || (!events.empty() && events.front().type == "challenge")) {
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
