#include "transport.h"

#include <algorithm>
#include <arpa/inet.h>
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
#include <openssl/rand.h>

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
struct FileError { const char *message; bool conflict = false; };
constexpr off_t FILE_LIMIT = 128 * 1024 * 1024;
constexpr size_t EDIT_LIMIT = 2 * 1024 * 1024;
using Attr = LIBSSH2_SFTP_ATTRIBUTES;
constexpr unsigned long FULL_ATTR = LIBSSH2_SFTP_ATTR_PERMISSIONS | LIBSSH2_SFTP_ATTR_SIZE |
    LIBSSH2_SFTP_ATTR_UIDGID | LIBSSH2_SFTP_ATTR_ACMODTIME;

std::string hexBytes(const unsigned char *raw, size_t length)
{
    constexpr char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(length * 2);
    for (size_t i = 0; i < length; ++i) {
        result += digits[raw[i] >> 4];
        result += digits[raw[i] & 15];
    }
    return result;
}

std::string digestOf(const std::vector<char> &bytes)
{
    unsigned char hash[EVP_MAX_MD_SIZE];
    unsigned int length = 0;
    if (EVP_Digest(bytes.data(), bytes.size(), hash, &length, EVP_sha256(), nullptr) != 1 || length != 32) {
        throw FileError{"无法校验文件内容"};
    }
    return hexBytes(hash, length);
}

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

std::string attributes(const Attr &attr, const std::string &link = {})
{
    bool ids = attr.flags & LIBSSH2_SFTP_ATTR_UIDGID;
    return "\"mode\":" + std::to_string((attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) ? attr.permissions : 0) +
        ",\"uid\":" + (ids ? std::to_string(attr.uid) : "-1") + ",\"gid\":" + (ids ? std::to_string(attr.gid) : "-1") +
        ",\"mtime\":" + std::to_string((attr.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) ? attr.mtime : 0) +
        ",\"size\":" + std::to_string((attr.flags & LIBSSH2_SFTP_ATTR_SIZE) ? attr.filesize : 0) +
        ",\"link\":" + quotedText(link);
}

struct FileResult {
    std::string entries, meta, digest, data;
    uint64_t offset = 0, capacity = 0, available = 0;
    bool conflict = false;
    size_t skipped = 0;
};

std::string fileReply(const char *error, const std::string &path = {}, const FileResult &out = {})
{
    return "{\"error\":" + quotedText(error) + ",\"path\":" + quotedText(path) + ",\"entries\":[" + out.entries +
        "],\"meta\":{" + (out.meta.empty() ? attributes({}) : out.meta) + "},\"digest\":" + quotedText(out.digest) +
        ",\"offset\":" + std::to_string(out.offset) + ",\"data\":" + quotedText(out.data) +
        ",\"capacity\":" + std::to_string(out.capacity) + ",\"available\":" + std::to_string(out.available) +
        ",\"skipped\":" + std::to_string(out.skipped) + ",\"conflict\":" + (out.conflict ? "true}" : "false}");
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
    return sftpEx(std::move(op), std::move(path), {}, fd);
}

bool Connection::sftpEx(std::string op, std::string path, std::string arg, int fd)
{
    bool transfer = op == "upload" || op == "download" || op == "readEdit" || op == "saveEdit" || op == "digest";
    bool target = op == "rename" || op == "copy";
    if (!transfer && !target && op != "list" && op != "mkdir" && op != "touch" && op != "unlink" &&
        op != "rmdir" && op != "stat" && op != "chmod" && op != "range" && op != "space" && op != "replace") return false;
    if (op == "range" && arg != "tail" && (arg.empty() || arg.size() > 16 ||
        arg.find_first_not_of("0123456789") != std::string::npos)) return false;
    if (!(op == "list" && path == ".") && !validPath(path)) return false;
    if (op != "list" && op != "stat" && op != "space" && path == "/") return false;
    if (target && (!validPath(arg) || arg == "/" || arg == path)) return false;
    if (op == "upload" && arg == "resume") {
        const auto name = path.substr(path.rfind('/') + 1);
        if (name.size() != 44 || name.substr(0, 7) != ".sftp-u" || name.substr(39) != ".part" ||
            name.substr(7, 32).find_first_not_of("0123456789abcdef") != std::string::npos) return false;
    }
    if (op == "replace") {
        const auto name = path.substr(path.rfind('/') + 1);
        if (!validPath(arg) || arg == "/" || name.size() != 44 || name.substr(0, 7) != ".sftp-u" ||
            name.substr(39) != ".part" || name.substr(7, 32).find_first_not_of("0123456789abcdef") != std::string::npos)
            return false;
    }
    if (op == "chmod" && (arg.size() < 3 || arg.size() > 4 || arg.find_first_not_of("01234567") != std::string::npos)) return false;
    if (op == "saveEdit" && (arg.size() != 64 || arg.find_first_not_of("0123456789abcdef") != std::string::npos)) return false;
    if (op == "digest" && (arg != "sha256" || fd < 0)) return false;
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::Ready || transferring || commandQueued || jumpActive || !result.empty()) return false;
    auto request = std::make_unique<Request>();
    request->op = std::move(op);
    request->path = std::move(path);
    request->arg = std::move(arg);
    if (transfer && (request->fd = fcntl(fd, F_DUPFD_CLOEXEC, 0)) < 0) return false;
    pending = std::move(request);
    streaming = pending->op == "upload" || pending->op == "download";
    control = 0;
    completedBytes = 0;
    totalBytes = 0;
    transferring = true;
    return true;
}

bool Connection::relay(Connection &target, std::string from, std::string staging, int64_t length)
{
    if (&target == this || !validPath(from) || !validPath(staging) || length < 0 || length > 9007199254740991LL) return false;
    const auto name = staging.substr(staging.rfind('/') + 1);
    if (name.size() != 44 || name.substr(0,7) != ".sftp-u" || name.substr(39) != ".part" ||
        name.substr(7,32).find_first_not_of("0123456789abcdef") != std::string::npos) return false;
    std::scoped_lock lock(mutex, target.mutex);
    for (auto *c : {this, &target}) {
        if (c->stop || c->phase != Phase::Ready || c->transferring || c->commandQueued || c->jumpActive || !c->result.empty()) return false;
    }
    auto src = std::make_unique<Request>(), dst = std::make_unique<Request>();
    src->op = "relayRead";
    dst->op = "relayWrite";
    src->path = std::move(from);
    dst->path = std::move(staging);
    src->length = dst->length = length;
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0, pair)) return false;
    src->fd = pair[0];
    dst->fd = pair[1];
    pending = std::move(src);
    target.pending = std::move(dst);
    for (auto *c : {this, &target}) {
        c->control = 0;
        c->totalBytes = length;
        c->completedBytes = 0;
        c->transferring = c->streaming = true;
    }
    return true;
}

bool Connection::transferControl(int command)
{
    std::lock_guard<std::mutex> lock(mutex);
    if (!streaming || !transferring || control == 2 || command < 0 || command > 2) return false;
    control = command;
    changed.notify_one();
    return true;
}

bool Connection::shell(std::string command)
{
    if (command.empty() || command.size() > 4096 || command.find('\0') != std::string::npos) return false;
    std::lock_guard<std::mutex> lock(mutex);
    if (stop || phase != Phase::Ready || transferring || commandQueued || jumpActive || !commandResult.empty())
        return false;
    pendingCommand = std::move(command);
    commandQueued = true;
    return true;
}

std::string Connection::shellPoll()
{
    std::lock_guard<std::mutex> lock(mutex);
    if (commandQueued) return {};
    return std::exchange(commandResult, {});
}

std::string Connection::transferStatus()
{
    std::lock_guard<std::mutex> lock(mutex);
    if (!streaming || !transferring) return {};
    return "{\"done\":" + std::to_string(completedBytes.load()) + ",\"total\":" +
        std::to_string(totalBytes.load()) + ",\"control\":" + std::to_string(control.load()) + "}";
}

std::string Connection::sftpPoll()
{
    std::lock_guard<std::mutex> lock(mutex);
    if (!result.empty()) return std::exchange(result, {});
    if (stop || phase == Phase::Closed) return fileReply("SSH 连接已关闭");
    return {};
}

void Connection::start(std::string host, int port, bool onlyFiles, std::string proxy, int viaPort, int kind,
    std::unique_ptr<Credentials> auth)
{
    proxyAuth = std::move(auth);
    proxyHost = std::move(proxy);
    proxyPort = viaPort;
    proxyKind = kind;
    filesOnly = onlyFiles;
    thread = std::thread(&Connection::run, this, std::move(host), port);
}

Connection::Tunnel::~Tunnel()
{
    if (fd >= 0) ::close(fd);
}

bool Connection::startVia(Connection &gateway, std::string host, int port, bool onlyFiles)
{
    if (host.empty() || port < 1 || port > 65535 || &gateway == this || thread.joinable()) return false;
    std::lock_guard<std::mutex> lock(gateway.mutex);
    if (gateway.stop || gateway.phase != Phase::Ready || gateway.filesOnly || gateway.jumpActive ||
        gateway.transferring || gateway.commandQueued || gateway.proxyKind == 3) return false;
    auto link = std::make_unique<Tunnel>();
    link->host = host;
    link->port = port;
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, pair)) return false;
    link->fd = pair[0];
    inbound = pair[1];
    filesOnly = onlyFiles;
    proxyKind = 3;
    thread = std::thread(&Connection::run, this, std::move(host), port);
    gateway.jump = std::move(link);
    gateway.jumpActive = true;
    return true;
}

Connection::~Connection()
{
    cancel();
    if (thread.joinable()) thread.join();
    if (inbound >= 0) ::close(inbound);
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
    if (filesOnly || stop || phase != Phase::Ready || inputs.size() >= 2048 || input->size() > INPUT_LIMIT - inputBytes) {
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
            if (source) libssh2_sftp_close_handle(source);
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
        if (owner.proxyKind == 3) {
            fd = std::exchange(owner.inbound, -1);
        } else if (owner.proxyKind) {
            if (owner.proxyHost.empty() || owner.proxyPort <= 0 || owner.proxyPort > 65535 ||
                (owner.proxyKind != 1 && owner.proxyKind != 2)) throw "代理设置无效";
            connectTo(owner.proxyHost, owner.proxyPort);
            negotiate(host, port);
        } else connectTo(host, port);
        retry([&] { return libssh2_session_handshake(session, fd); }, "SSH 握手失败");
        const char *hash = libssh2_hostkey_hash(session, LIBSSH2_HOSTKEY_HASH_SHA256);
        if (!hash) throw "无法读取 SSH 主机指纹";
        auto fingerprint = encode(hash, 32);
        while (!fingerprint.empty() && fingerprint.back() == '=') fingerprint.pop_back();
        owner.emit("fingerprint", "SHA256:" + fingerprint);
        authenticate();
        if (owner.filesOnly) {
            retry([&] {
                files = libssh2_sftp_init(session);
                return files ? 0 : libssh2_session_last_errno(session);
            }, "服务器未启用 SFTP 或拒绝访问");
            if (!files) throw "SFTP 通道打开失败";
        } else {
            openShell();
        }
        libssh2_keepalive_config(session, 1, KEEPALIVE_SECONDS);
        owner.emit("ready");
        pump();
    }

private:
    Connection &owner;
    int fd = -1;
    LIBSSH2_SESSION *session = nullptr;
    LIBSSH2_CHANNEL *channel = nullptr;
    LIBSSH2_SFTP *files = nullptr;
    LIBSSH2_SFTP_HANDLE *handle = nullptr;
    LIBSSH2_SFTP_HANDLE *source = nullptr;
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

    void negotiate(const std::string &host, int port)
    {
        auto auth = std::move(owner.proxyAuth);
        if (auth && (!auth->user.size() || !auth->password.size() || auth->user.size() > 255 ||
            auth->password.size() > 255 || std::memchr(auth->user.data(), ':', auth->user.size())))
            throw "代理用户名或密码格式无效";
        if (host.empty() || host.size() > 253 || host.find_first_not_of(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:") != std::string::npos)
            throw "代理目标需为 ASCII 域名或 IP";
        unsigned char ip[16]{};
        const bool v6 = inet_pton(AF_INET6, host.c_str(), ip) == 1;
        if (!v6 && host.find(':') != std::string::npos) throw "代理目标 IPv6 格式错误";
        const auto end = Clock::now() + 15s;
        auto exchange = [&](std::string data, bool sendBytes) {
            for (size_t at = 0; at < data.size();) {
                check(end);
                pollfd p{fd, static_cast<short>(sendBytes ? POLLOUT : POLLIN), 0};
                auto rc = ::poll(&p, 1, 50);
                if (!rc || (rc < 0 && errno == EINTR)) continue;
                if (rc < 0) throw "代理连接失败";
                auto n = sendBytes ? ::send(fd, data.data()+at, data.size()-at, MSG_NOSIGNAL) :
                    ::recv(fd, data.data()+at, data.size()-at, 0);
                if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) continue;
                if (n <= 0) throw "代理已断开";
                at += static_cast<size_t>(n);
            }
            return data;
        };
        auto receive = [&](size_t n) { return exchange(std::string(n, '\0'), false); };
        auto sendSecret = [&](const Buffer &secret) {
            for (size_t at = 0; at < secret.size();) {
                check(end);
                pollfd p{fd, POLLOUT, 0};
                auto rc = ::poll(&p, 1, 50);
                if (!rc || (rc < 0 && errno == EINTR)) continue;
                if (rc < 0) throw "代理认证失败";
                auto n = ::send(fd, secret.data()+at, secret.size()-at, MSG_NOSIGNAL);
                if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) continue;
                if (n <= 0) throw "代理认证连接中断";
                at += static_cast<size_t>(n);
            }
        };
        if (owner.proxyKind == 2) {
            const auto name = (v6 ? "[" + host + "]" : host) + ":" + std::to_string(port);
            exchange("CONNECT " + name + " HTTP/1.1\r\nHost: " + name + "\r\n", true);
            if (auth) {
                Buffer plain, token;
                const size_t n = auth->user.size() + 1 + auth->password.size();
                plain.bytes.resize(n+1);
                std::memcpy(plain.bytes.data(), auth->user.data(), auth->user.size());
                plain.bytes[auth->user.size()] = ':';
                std::memcpy(plain.bytes.data()+auth->user.size()+1, auth->password.data(), auth->password.size());
                token.bytes.resize(4*((n+2)/3)+1);
                if (EVP_EncodeBlock(reinterpret_cast<unsigned char *>(token.bytes.data()),
                    reinterpret_cast<const unsigned char *>(plain.data()), n) != static_cast<int>(token.size()))
                    throw "无法生成代理认证头";
                exchange("Proxy-Authorization: Basic ", true);
                sendSecret(token);
                exchange("\r\n", true);
            }
            exchange("\r\n", true);
            std::string headers;
            while (headers.size() < 16384) {
                headers += receive(1);
                if (headers.size() >= 4 && headers.compare(headers.size()-4,4,"\r\n\r\n") == 0) {
                    if ((headers.rfind("HTTP/1.1 200 ",0) && headers.rfind("HTTP/1.0 200 ",0)))
                        throw "HTTP CONNECT 代理拒绝连接，请核对认证及转发权限";
                    return;
                }
            }
            throw "HTTP CONNECT 响应过长";
        }
        exchange(std::string(auth ? "\x05\x01\x02" : "\x05\x01\x00",3), true);
        if (receive(2) != std::string(auth ? "\x05\x02" : "\x05\x00",2)) throw "SOCKS5 代理不接受所选认证方式";
        if (auth) {
            exchange(std::string(1, '\x01') + static_cast<char>(auth->user.size()), true);
            sendSecret(auth->user);
            exchange(std::string(1, static_cast<char>(auth->password.size())), true);
            sendSecret(auth->password);
            if (receive(2) != std::string("\x01\x00",2)) throw "SOCKS5 代理认证失败";
        }
        std::string request("\x05\x01\x00",3);
        if (v6 || inet_pton(AF_INET, host.c_str(), ip) == 1) {
            request += static_cast<char>(v6 ? 4 : 1);
            request.append(reinterpret_cast<char *>(ip), v6 ? 16 : 4);
        } else {
            request += '\x03';
            request += static_cast<char>(host.size());
            request += host;
        }
        request += static_cast<char>(port >> 8);
        request += static_cast<char>(port & 255);
        exchange(request, true);
        auto reply = receive(4);
        if (reply[0] != 5 || reply[1] || reply[2]) throw "SOCKS5 目标连接失败";
        size_t count = reply[3] == 1 ? 4 : reply[3] == 4 ? 16 : reply[3] == 3 ?
            static_cast<unsigned char>(receive(1)[0]) : 0;
        if (!count) throw "SOCKS5 地址格式无效";
        receive(count + 2);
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

    std::string listFiles(std::string &path, size_t &skipped)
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
            if (name == "." || name == "..") continue;
            bool dir = LIBSSH2_SFTP_S_ISDIR(attr.permissions);
            bool link = LIBSSH2_SFTP_S_ISLNK(attr.permissions);
            if (!validName(name) || !(attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) ||
                (!dir && !link && !LIBSSH2_SFTP_S_ISREG(attr.permissions))) {
                ++skipped;
                continue;
            }
            if (++visible > 2048) throw FileError{"目录项目过多，请选择较小的目录"};
            if (!entries.empty()) entries += ',';
            entries += "{\"name\":" + quotedText(name) + ",\"dir\":" + (dir ? "true" : "false") +
                "," + attributes(attr, link ? "链接" : "") + "}";
        }
        return entries;
    }

    void closeRemote(LIBSSH2_SFTP_HANDLE *&file)
    {
        if (!file) return;
        fileCall([&] {
            int rc = libssh2_sftp_close_handle(file);
            if (rc != AGAIN) file = nullptr;
            return rc;
        }, "关闭远程文件失败");
    }

    Attr statPath(const std::string &path)
    {
        Attr attr{};
        fileCall([&] { return libssh2_sftp_lstat(files, path.c_str(), &attr); }, "无法读取远端属性，文件可能已移动或删除");
        if (!(attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS)) throw FileError{"服务器未提供文件类型"};
        return attr;
    }

    Attr statOpen()
    {
        Attr attr{};
        fileCall([&] { return libssh2_sftp_fstat(handle, &attr); }, "无法核对远程文件属性");
        return attr;
    }

    std::string linkText(const std::string &path)
    {
        char text[4097];
        try {
            auto len = fileCall([&] { return libssh2_sftp_readlink(files, path.c_str(), text, sizeof(text)); },
                "无法读取链接目标");
            std::string value(text, len);
            // A relative link can contain . and .., but is display-only. Never follow it here.
            for (size_t i = 0; i < value.size();) {
                auto end = value.find('/', i);
                auto part = value.substr(i, end - i);
                if (!part.empty() && part != "." && part != ".." && !validName(part)) return "链接目标不可显示";
                if (end == std::string::npos) break;
                i = end + 1;
            }
            if (!value.empty()) return value;
        } catch (FileError) { /* still show the link's own metadata */ }
        return "链接目标不可用";
    }

    static constexpr unsigned long NEW_FILE = LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_EXCL;

    void manage(const Connection::Request &req, FileResult &out)
    {
        const auto &path = req.path;
        if (req.op == "touch") return openRemote(path, LIBSSH2_SFTP_OPENFILE, NEW_FILE);
        auto attr = statPath(path);
        bool link = LIBSSH2_SFTP_S_ISLNK(attr.permissions);
        bool dir = LIBSSH2_SFTP_S_ISDIR(attr.permissions);
        bool regular = LIBSSH2_SFTP_S_ISREG(attr.permissions);
        if (!link && !dir && !regular) throw FileError{"不支持操作特殊文件"};
        if (req.op == "space") {
            if (!dir) throw FileError{"请指定普通目录"};
            LIBSSH2_SFTP_STATVFS v{};
            fileCall([&] { return libssh2_sftp_statvfs(files, path.data(), path.size(), &v); },
                "服务器不提供磁盘容量信息");
            if (!v.f_frsize || !v.f_blocks || v.f_bavail > v.f_blocks ||
                v.f_blocks > 9007199254740991ULL / v.f_frsize) throw FileError{"磁盘容量无法准确表示"};
            out.capacity = v.f_frsize * v.f_blocks;
            out.available = v.f_frsize * v.f_bavail;
        } else if (req.op == "range") {
            if (!regular) throw FileError{"仅支持预览普通文件"};
            openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
            auto current = statOpen();
            if (!(current.flags & LIBSSH2_SFTP_ATTR_SIZE) || !LIBSSH2_SFTP_S_ISREG(current.permissions) ||
                current.filesize > 9007199254740991ULL) throw FileError{"无法确认预览范围"};
            constexpr uint64_t limit = 65536;
            const uint64_t length = current.filesize;
            const auto begin = req.arg == "tail" ? (length > limit ? length - limit : 0) :
                std::min<uint64_t>(length, std::strtoull(req.arg.c_str(), nullptr, 10));
            out.meta = attributes(current);
            out.offset = begin;
            if (begin) libssh2_sftp_seek64(handle, begin);
            std::vector<char> bytes(std::min(limit, length - begin));
            size_t used = 0;
            while (used < bytes.size()) {
                auto n = fileCall([&] { return libssh2_sftp_read(handle, bytes.data() + used, bytes.size() - used); },
                    "读取预览失败");
                if (!n) throw FileError{"文件读取期间发生截断，请刷新"};
                used += n;
            }
            if (used) out.data = encode(bytes.data(), static_cast<int>(used));
        } else if (req.op == "stat") {
            out.meta = attributes(attr, link ? linkText(path) : "");
        } else if (req.op == "chmod") {
            if (link) throw FileError{"不能通过符号链接修改权限"};
            Attr set{};
            set.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS;
            set.permissions = std::strtoul(req.arg.c_str(), nullptr, 8);
            fileCall([&] { return libssh2_sftp_setstat(files, path.c_str(), &set); }, "修改权限失败");
            auto after = statPath(path);
            if ((after.permissions & 07777) != std::strtoul(req.arg.c_str(), nullptr, 8)) throw FileError{"服务器未完整应用权限，请刷新核对"};
            out.meta = attributes(after);
        } else if (req.op == "replace") {
            if (link || !regular || dir) throw FileError{"上传临时项不是普通文件"};
            const auto target = statPath(req.arg);
            if (LIBSSH2_SFTP_S_ISLNK(target.permissions) || !LIBSSH2_SFTP_S_ISREG(target.permissions))
                throw FileError{"仅覆盖普通文件，未修改目标"};
            if (path.substr(0, path.rfind('/')) != req.arg.substr(0, req.arg.rfind('/')) ||
                (target.permissions & 07000) || !(target.permissions & 0200) ||
                (target.flags & FULL_ATTR) != FULL_ATTR || (attr.flags & FULL_ATTR) != FULL_ATTR ||
                target.uid != attr.uid || target.gid != attr.gid) throw FileError{"无法保留原属主、组或权限，拒绝覆盖"};
            if ((target.permissions & 0777) != (attr.permissions & 0777)) {
                Attr mode{};
                mode.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS;
                mode.permissions = target.permissions & 0777;
                fileCall([&] { return libssh2_sftp_setstat(files, path.c_str(), &mode); }, "无法保留原权限");
            }
            const auto staged = statPath(path);
            if (staged.permissions != target.permissions || staged.uid != target.uid || staged.gid != target.gid ||
                staged.filesize != attr.filesize || !sameVersion(target, statPath(req.arg)))
                throw FileError{"替换时文件已变更，请重新核对"};
            auto rc = fileCall([&] { return libssh2_sftp_posix_rename_ex(files, path.data(), path.size(),
                req.arg.data(), req.arg.size()); }, "无法原子覆盖，请检查服务器支持和权限");
            if (rc != 0) throw FileError{"服务器不支持原子覆盖"};
        } else if (req.op == "unlink") {
            if (dir) throw FileError{"不能按文件删除目录"};
            fileCall([&] { return libssh2_sftp_unlink(files, path.c_str()); }, "文件删除失败，请检查权限");
        } else if (req.op == "rmdir") {
            if (!dir) throw FileError{"目标不是普通目录"};
            fileCall([&] { return libssh2_sftp_rmdir(files, path.c_str()); }, "删除目录失败，可能非空或无权限");
        } else if (req.op == "rename") {
            const auto &target = req.arg;
            Attr existing{};
            bool exists = true;
            try {
                fileCall([&] { return libssh2_sftp_lstat(files, target.c_str(), &existing); }, "无法检查目标是否已存在");
            } catch (FileError) {
                if (libssh2_sftp_last_error(files) != LIBSSH2_FX_NO_SUCH_FILE) throw;
                exists = false;
            }
            if (exists) throw FileError{"目标已存在，未覆盖"};
            // Use v3 no-replace rename, not the convenience macro with overwrite flags.
            fileCall([&] { return libssh2_sftp_rename_ex(files, path.data(), static_cast<unsigned>(path.size()),
                target.data(), static_cast<unsigned>(target.size()), 0); }, "移动失败，请检查目标名称、权限和文件系统");
        } else throw FileError{"未知文件操作"};
    }

    void writeRemote(const char *data, size_t length)
    {
        while (length) {
            const size_t part = std::min<size_t>(length, 32768);
            auto n = fileCall([&] {
                auto rc = libssh2_sftp_write(handle, data, part);
                return rc == 0 ? AGAIN : rc;
            }, "远程文件写入失败");
            data += n;
            length -= n;
        }
    }

    void copyFile(const Connection::Request &request)
    {
        auto attr = statPath(request.path);
        if (!LIBSSH2_SFTP_S_ISREG(attr.permissions) || !(attr.flags & LIBSSH2_SFTP_ATTR_SIZE)) {
            throw FileError{"仅支持复制普通文件"};
        }
        if (attr.filesize > FILE_LIMIT) throw FileError{"单文件不能超过 128 MiB"};
        openRemote(request.path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
        auto actual = statOpen();
        if (!LIBSSH2_SFTP_S_ISREG(actual.permissions) || !(actual.flags & LIBSSH2_SFTP_ATTR_SIZE) ||
            actual.filesize != attr.filesize) throw FileError{"源文件已变更，请刷新"};
        source = std::exchange(handle, nullptr);
        openRemote(request.arg, LIBSSH2_SFTP_OPENFILE, NEW_FILE);
        std::vector<char> block(32768);
        for (size_t left = static_cast<size_t>(attr.filesize); left;) {
            auto n = fileCall([&] { return libssh2_sftp_read(source, block.data(), std::min(left, block.size())); },
                "源文件读取失败，目标可能不完整");
            if (!n) throw FileError{"源文件发生变化，目标可能不完整"};
            writeRemote(block.data(), n);
            left -= n;
        }
    }

    Boundary boundary;
    Deadline nextPing{};

    // Yield only between completed SFTP calls, never while libssh2 owns a pending write.
    void transferCheckpoint()
    {
        for (;;) {
            if (owner.stop) throw Cancelled{};
            if (owner.control == 2) throw FileError{"已取消，目标可能保留部分内容"};
            if (channel) terminalTurn(false);
            keepAlive();
            if (owner.control == 0) break;
            std::unique_lock<std::mutex> lock(owner.mutex);
            owner.changed.wait_for(lock, 50ms, [&] { return owner.stop || owner.control != 1; });
        }
    }

    void verifyPrefix(int local, off_t length)
    {
        std::vector<char> remote(32768), here(32768);
        for (off_t offset = 0; offset < length;) {
            transferCheckpoint();
            size_t limit = std::min<off_t>(length - offset, remote.size());
            auto n = fileCall([&] { return libssh2_sftp_read(handle, remote.data(), limit); }, "续传时读取远端失败");
            if (!n) throw FileError{"续传文件已改变"};
            for (ssize_t i = 0; i < n;) {
                auto got = pread(local, here.data() + i, n - i, offset + i);
                if (got < 0 && errno == EINTR) continue;
                if (got <= 0) throw FileError{"无法读取本地续传文件"};
                i += got;
            }
            if (std::memcmp(remote.data(), here.data(), n)) throw FileError{"已有部分与源文件不一致，未续传"};
            offset += n;
        }
    }

    void relayTransfer(const Connection::Request &req)
    {
        const bool reading = req.op == "relayRead";
        transferEnd = Deadline::max();
        transferCheckpoint();
        Attr initial{};
        if (reading) {
            initial = statPath(req.path);
            if (!LIBSSH2_SFTP_S_ISREG(initial.permissions) || (initial.flags & FULL_ATTR) != FULL_ATTR ||
                initial.filesize != static_cast<uint64_t>(req.length)) throw FileError{"来源文件已变化"};
            openRemote(req.path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
            if (!sameVersion(initial, statOpen())) throw FileError{"来源文件已变化"};
        } else openRemote(req.path, LIBSSH2_SFTP_OPENFILE, NEW_FILE);
        std::vector<char> data(32768);
        for (int64_t pos = 0; pos < req.length;) {
            transferCheckpoint();
            const size_t count = std::min<int64_t>(data.size(), req.length - pos);
            const ssize_t n = reading ? fileCall([&] { return libssh2_sftp_read(handle, data.data(), count); },
                "来源读取失败") : static_cast<ssize_t>(count);
            if (n <= 0) throw FileError{"来源提前结束"};
            for (ssize_t i = 0; i < n;) {
                auto rc = reading ? ::send(req.fd, data.data()+i, n-i, MSG_NOSIGNAL) : ::recv(req.fd, data.data()+i, n-i, 0);
                if (rc > 0) { i += rc; continue; }
                if (rc == 0 || (errno != EAGAIN && errno != EINTR && errno != EWOULDBLOCK)) throw FileError{"另一端传输已停止"};
                transferCheckpoint();
                pollfd p{req.fd, static_cast<short>(reading ? POLLOUT : POLLIN), 0};
                ::poll(&p, 1, 50);
            }
            if (!reading) writeRemote(data.data(), n);
            pos += n;
            owner.completedBytes = pos;
        }
        const auto actual = statOpen();
        if (!(actual.flags & LIBSSH2_SFTP_ATTR_SIZE) || actual.filesize != static_cast<uint64_t>(req.length) ||
            (reading && (!sameVersion(initial, actual) || !sameVersion(initial, statPath(req.path)))))
            throw FileError{"跨会话文件核验失败"};
    }

    void transfer(const Connection::Request &request)
    {
        static_assert(sizeof(off_t) >= 8, "SFTP streaming requires 64-bit file offsets");
        transferEnd = Deadline::max(); // inactivity bounded by fileCall, not by file size
        transferCheckpoint();
        int local = request.fd;
        bool upload = request.op == "upload";
        bool resume = request.arg == "resume";
        struct stat info{};
        int mode = fcntl(local, F_GETFL);
        if (mode < 0 || fstat(local, &info) || !S_ISREG(info.st_mode) || info.st_size < 0 ||
            (mode & O_ACCMODE) == (upload ? O_WRONLY : O_RDONLY)) throw FileError{"无法访问本地文件"};
        if (!upload && ((!resume && info.st_size) || (mode & O_APPEND))) throw FileError{"需要空白本地文件，已取消以避免覆盖"};
        constexpr int64_t safeSize = 9007199254740991LL;
        if (info.st_size > safeSize) throw FileError{"文件超过安全偏移范围"};
        const auto &path = request.path;
        off_t expected = info.st_size;
        off_t start = 0;
        Attr initial{};
        if (upload) {
            bool exists = resume;
            if (resume) {
                try { initial = statPath(path); }
                catch (FileError) {
                    if (libssh2_sftp_last_error(files) != LIBSSH2_FX_NO_SUCH_FILE) throw;
                    exists = false;
                }
            }
            if (exists) {
                if (!LIBSSH2_SFTP_S_ISREG(initial.permissions) || initial.filesize > static_cast<uint64_t>(expected) ||
                    (initial.flags & FULL_ATTR) != FULL_ATTR) throw FileError{"远程续传文件类型或大小不匹配"};
                start = static_cast<off_t>(initial.filesize);
                openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ | LIBSSH2_FXF_WRITE);
                if (!sameVersion(initial, statOpen())) throw FileError{"远端续传文件发生变化"};
                verifyPrefix(local, start);
                if (!sameVersion(initial, statOpen())) throw FileError{"校验期间续传文件变化"};
                libssh2_sftp_seek64(handle, start);
            } else openRemote(path, LIBSSH2_SFTP_OPENFILE, NEW_FILE);
        } else {
            LIBSSH2_SFTP_ATTRIBUTES attr{};
            fileCall([&] { return libssh2_sftp_lstat(files, path.c_str(), &attr); }, "无法读取远程文件属性");
            if (!(attr.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) || !LIBSSH2_SFTP_S_ISREG(attr.permissions) ||
                !(attr.flags & LIBSSH2_SFTP_ATTR_SIZE)) throw FileError{"仅支持下载普通文件"};
            if (attr.filesize > safeSize) throw FileError{"文件超过安全偏移范围"};
            expected = static_cast<off_t>(attr.filesize);
            initial = attr;
            start = info.st_size;
            if (start > expected) throw FileError{"本地续传文件大于远端文件"};
            openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
            if (start) verifyPrefix(local, start);
        }
        owner.totalBytes = expected;
        owner.completedBytes = start;
        std::vector<char> block(32768);
        for (off_t pos = start; pos < expected;) {
            transferCheckpoint();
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
            owner.completedBytes = pos;
        }
        struct stat after{};
        if (fstat(local, &after) || after.st_size != expected || (upload &&
            (after.st_mtim.tv_sec != info.st_mtim.tv_sec || after.st_mtim.tv_nsec != info.st_mtim.tv_nsec)))
            throw FileError{"传输期间本地文件已改变，请核对"};
        const auto finalAttr = statOpen();
        if (!upload && (initial.flags & FULL_ATTR) == FULL_ATTR && !sameVersion(initial, finalAttr))
            throw FileError{"传输期间远端文件发生变化，请核对"};
        if (!(finalAttr.flags & LIBSSH2_SFTP_ATTR_SIZE) || finalAttr.filesize != static_cast<uint64_t>(expected))
            throw FileError{"远端文件大小校验失败"};
        if (!upload && fsync(local)) throw FileError{"保存本地文件失败"};
    }

    static bool sameVersion(const Attr &a, const Attr &b)
    {
        return (a.flags & FULL_ATTR) == FULL_ATTR && (b.flags & FULL_ATTR) == FULL_ATTR &&
            a.permissions == b.permissions && a.uid == b.uid && a.gid == b.gid && a.filesize == b.filesize && a.mtime == b.mtime;
    }

    // For edits keep both reads and writes bounded; hash the exact byte sequence, including BOM and line endings.
    Attr readSnapshot(const std::string &path, std::vector<char> &data, bool saving)
    {
        Attr before;
        try {
            before = statPath(path);
        } catch (FileError) {
            if (saving && libssh2_sftp_last_error(files) == LIBSSH2_FX_NO_SUCH_FILE) throw FileError{"原文件已消失，请另存为", true};
            throw;
        }
        if (!LIBSSH2_SFTP_S_ISREG(before.permissions) || (before.flags & FULL_ATTR) != FULL_ATTR) {
            throw FileError{"仅支持具有完整属性的普通文件，不编辑链接", saving};
        }
        if (before.filesize > EDIT_LIMIT) throw FileError{"可编辑文件不能超过 2 MiB", saving};
        openRemote(path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
        if (!sameVersion(before, statOpen())) throw FileError{"远端文件已变化，请重新读取", true};
        data.resize(static_cast<size_t>(before.filesize));
        for (size_t pos = 0; pos < data.size();) {
            auto n = fileCall([&] { return libssh2_sftp_read(handle, data.data() + pos,
                std::min<size_t>(data.size() - pos, 32768)); }, "读取文件内容失败");
            if (!n) throw FileError{"远端文件已变化，请重新读取", true};
            pos += n;
        }
        if (!sameVersion(before, statOpen())) throw FileError{"读取时远端文件已变化", true};
        closeRemote(handle);
        if (!sameVersion(before, statPath(path))) throw FileError{"读取时远端文件已变化", true};
        return before;
    }

    void prepareEdit(const Attr &old, size_t length)
    {
        const auto actual = statOpen();
        if ((actual.flags & FULL_ATTR) != FULL_ATTR || !LIBSSH2_SFTP_S_ISREG(actual.permissions) ||
            actual.uid != old.uid || actual.filesize != length) throw FileError{"无法安全保留文件属主或内容，请另存为"};
        Attr set{};
        if (actual.gid != old.gid) {
            set.flags = LIBSSH2_SFTP_ATTR_UIDGID;
            set.uid = old.uid;
            set.gid = old.gid;
            fileCall([&] { return libssh2_sftp_fsetstat(handle, &set); }, "无法保留文件用户组，请另存为");
        }
        set.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS;
        set.permissions = old.permissions & 0777;
        fileCall([&] { return libssh2_sftp_fsetstat(handle, &set); }, "无法保留原权限，请另存为");
        auto verified = statOpen();
        if ((verified.flags & FULL_ATTR) != FULL_ATTR || verified.permissions != old.permissions ||
            verified.uid != old.uid || verified.gid != old.gid || verified.filesize != length) {
            throw FileError{"临时文件权限或大小校验失败"};
        }
        fileCall([&] { return libssh2_sftp_fsync(handle); }, "服务器无法安全刷盘，请另存为");
        closeRemote(handle);
    }

    void editFile(const Connection::Request &req, FileResult &out, std::string &cleanup)
    {
        bool saving = req.op == "saveEdit";
        struct stat info{};
        int flags = fcntl(req.fd, F_GETFL);
        if (flags < 0 || fstat(req.fd, &info) || !S_ISREG(info.st_mode) || info.st_size < 0 ||
            (flags & O_ACCMODE) == (saving ? O_WRONLY : O_RDONLY)) throw FileError{"无法访问编辑缓冲文件"};
        if (!saving && (info.st_size || (flags & O_APPEND))) throw FileError{"需要空白编辑缓冲文件"};
        if (static_cast<uint64_t>(info.st_size) > EDIT_LIMIT) throw FileError{"可编辑文件不能超过 2 MiB"};
        std::vector<char> bytes;
        const auto attr = readSnapshot(req.path, bytes, saving);
        const auto original = digestOf(bytes);
        if (!saving) {
            for (size_t pos = 0; pos < bytes.size();) {
                auto n = pwrite(req.fd, bytes.data() + pos, bytes.size() - pos, static_cast<off_t>(pos));
                if (n < 0 && errno == EINTR) continue;
                if (n <= 0) throw FileError{"无法保存编辑缓冲文件"};
                pos += n;
            }
            out.digest = original;
            out.meta = attributes(attr);
            return;
        }
        if (original != req.arg) throw FileError{"原文件已被修改，请重新读取或另存为", true};
        if ((attr.permissions & 07000) || !(attr.permissions & 0200)) {
            throw FileError{"特殊权限或只读文件不支持直接替换，请另存为"};
        }
        bytes.resize(static_cast<size_t>(info.st_size));
        for (size_t pos = 0; pos < bytes.size();) {
            auto n = pread(req.fd, bytes.data() + pos, bytes.size() - pos, static_cast<off_t>(pos));
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) throw FileError{"无法读取编辑内容"};
            pos += n;
        }
        auto updated = digestOf(bytes);
        unsigned char nonce[16];
        if (RAND_bytes(nonce, sizeof(nonce)) != 1) throw FileError{"无法创建唯一临时文件名"};
        auto temp = req.path.substr(0, req.path.rfind('/') + 1) + ".sftp-" + hexBytes(nonce, sizeof(nonce)) + ".tmp";
        if (!validPath(temp)) throw FileError{"临时路径过长"};
        openRemote(temp, LIBSSH2_SFTP_OPENFILE, NEW_FILE);
        cleanup = temp; // Only unlink a name we created with EXCL, never the user's original.
        writeRemote(bytes.data(), bytes.size());
        prepareEdit(attr, bytes.size());
        auto staged = readSnapshot(temp, bytes, false);
        if (staged.permissions != attr.permissions || staged.uid != attr.uid || staged.gid != attr.gid ||
            digestOf(bytes) != updated) throw FileError{"临时文件校验失败"};
        auto now = readSnapshot(req.path, bytes, true);
        if (!sameVersion(attr, now) || digestOf(bytes) != req.arg) throw FileError{"保存时原文件已改变，未覆盖", true};
        // v3 has no compare-and-swap. Narrow the race window and refuse non-atomic fallbacks.
        auto status = fileCall([&] { return libssh2_sftp_posix_rename_ex(files, temp.data(), temp.size(),
            req.path.data(), req.path.size()); }, "服务器无法原子替换，请检查权限或另存为");
        if (status != 0) throw FileError{"服务器不支持原子替换，请另存为"};
        cleanup.clear();
        out.meta = attributes(staged);
        out.digest = std::move(updated);
    }

    // Hash both descriptors in the worker, never materialize a whole file in ArkTS.
    void compareDigest(const Connection::Request &req, FileResult &out)
    {
        struct stat before{}, after{};
        if (fstat(req.fd, &before) || !S_ISREG(before.st_mode) || before.st_size < 0 ||
            before.st_size > 256 * 1024 * 1024) throw FileError{"仅支持 256 MiB 以内普通文件"};
        const auto remote = statPath(req.path);
        if ((remote.flags & FULL_ATTR) != FULL_ATTR || !LIBSSH2_SFTP_S_ISREG(remote.permissions) ||
            remote.filesize != static_cast<uint64_t>(before.st_size)) throw FileError{"文件大小或类型已变更"};
        openRemote(req.path, LIBSSH2_SFTP_OPENFILE, LIBSSH2_FXF_READ);
        if (!sameVersion(remote, statOpen())) throw FileError{"远端文件已变化"};
        using Hash = std::unique_ptr<EVP_MD_CTX, decltype(&EVP_MD_CTX_free)>;
        Hash local(EVP_MD_CTX_new(), EVP_MD_CTX_free), server(EVP_MD_CTX_new(), EVP_MD_CTX_free);
        if (!local || !server || EVP_DigestInit_ex(local.get(), EVP_sha256(), nullptr) != 1 ||
            EVP_DigestInit_ex(server.get(), EVP_sha256(), nullptr) != 1) throw FileError{"无法初始化摘要"};
        std::vector<char> chunk(32768);
        for (off_t pos = 0; pos < before.st_size;) {
            transferCheckpoint();
            const auto length = std::min<off_t>(before.st_size - pos, chunk.size());
            auto n = fileCall([&] { return libssh2_sftp_read(handle, chunk.data(), length); }, "读取远端摘要失败");
            if (!n || EVP_DigestUpdate(server.get(), chunk.data(), n) != 1) throw FileError{"远端文件截断或摘要失败"};
            for (ssize_t used = 0; used < n;) {
                auto got = pread(req.fd, chunk.data(), n-used, pos+used);
                if (got < 0 && errno == EINTR) continue;
                if (got <= 0 || EVP_DigestUpdate(local.get(), chunk.data(), got) != 1) throw FileError{"本机摘要读取失败"};
                used += got;
            }
            pos += n;
        }
        if (fstat(req.fd, &after) || before.st_size != after.st_size || before.st_mtim.tv_sec != after.st_mtim.tv_sec ||
            before.st_mtim.tv_nsec != after.st_mtim.tv_nsec || !sameVersion(remote, statOpen()) ||
            !sameVersion(remote, statPath(req.path))) throw FileError{"校验期间文件已变更"};
        unsigned char a[EVP_MAX_MD_SIZE], b[EVP_MAX_MD_SIZE];
        unsigned int na = 0, nb = 0;
        if (EVP_DigestFinal_ex(local.get(),a,&na) != 1 || EVP_DigestFinal_ex(server.get(),b,&nb) != 1 ||
            na != 32 || nb != 32) throw FileError{"计算摘要失败"};
        out.meta = attributes(remote);
        out.digest = hexBytes(a, na);
        out.data = hexBytes(b, nb);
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
        FileResult out;
        std::string cleanup;
        auto &path = request->path;
        try {
            const char *unavailable = "服务器未启用 SFTP 或拒绝访问";
            if (!files) fileCall([&] {
                files = libssh2_sftp_init(session);
                return files ? 0 : libssh2_session_last_errno(session);
            }, unavailable);
            if (!files) throw FileError{unavailable};
            if (request->op == "digest") compareDigest(*request, out);
            else if (request->op == "relayRead" || request->op == "relayWrite") relayTransfer(*request);
            else if (request->op == "list") out.entries = listFiles(path, out.skipped);
            else if (request->op == "mkdir") {
                fileCall([&] { return libssh2_sftp_mkdir(files, path.c_str(), 0700); }, "创建失败，目录可能已存在或无权限");
            } else if (request->op == "upload" || request->op == "download") transfer(*request);
            else if (request->op == "copy") copyFile(*request);
            else if (request->op == "readEdit" || request->op == "saveEdit") editFile(*request, out, cleanup);
            else manage(*request, out);
        } catch (FileError e) {
            error = e.message;
            out.conflict = e.conflict;
        }
        for (auto p : {&handle, &source}) {
            try { closeRemote(*p); }
            catch (FileError e) { if (!*error) error = e.message; }
        }
        if (!cleanup.empty()) {
            try {
                fileCall([&] { return libssh2_sftp_unlink(files, cleanup.c_str()); }, "无法清理临时文件");
            } catch (FileError) { error = "保存失败，远端可能留有 .sftp- 临时文件"; }
        }
        if (files && !owner.filesOnly) {
            retry([&] {
                int rc = libssh2_sftp_shutdown(files);
                if (rc != AGAIN) files = nullptr;
                return rc;
            }, "SFTP 通道关闭失败");
        }
        auto reply = fileReply(error, path, out);
        request.reset();
        std::lock_guard<std::mutex> lock(owner.mutex);
        owner.result = std::move(reply);
        owner.transferring = false;
    }

    void keepAlive()
    {
        if (Clock::now() < nextPing) return;
        int seconds = 0;
        retry([&] { return libssh2_keepalive_send(session, &seconds); }, "SSH 保活失败", true);
        nextPing = Clock::now() + std::chrono::seconds(std::clamp(seconds, 1, KEEPALIVE_SECONDS));
    }

    // Server-side operations are a single bounded request, separate from SFTP replies.
    void processCommand()
    {
        std::string command;
        {
            std::lock_guard<std::mutex> lock(owner.mutex);
            if (!owner.commandQueued) return;
            command = std::move(owner.pendingCommand);
        }
        bool ok = false;
        int exitCode = -1;
        std::string output, errorText;
        LIBSSH2_CHANNEL *remote = nullptr;
        try {
            auto deadline = Clock::now() + 5min;
            auto call = [&](auto fn, const char *message) {
                auto end = std::min(deadline, Clock::now() + 20s);
                for (;;) {
                    if (owner.stop) throw Cancelled{};
                    if (Clock::now() >= end) throw FileError{message};
                    keepAlive();
                    auto rc = fn();
                    if (rc != LIBSSH2_ERROR_EAGAIN) return rc;
                    waitSocket();
                }
            };
            for (;;) {
                if (owner.stop) throw Cancelled{};
                remote = libssh2_channel_open_session(session);
                if (remote) break;
                if (libssh2_session_last_errno(session) != LIBSSH2_ERROR_EAGAIN) throw FileError{"无法打开服务器命令通道"};
                if (Clock::now() >= deadline) throw FileError{"服务器命令通道超时"};
                waitSocket();
            }
            if (call([&] { return libssh2_channel_process_startup(remote, "exec", 4, command.data(),
                static_cast<unsigned>(command.size())); }, "无法启动压缩命令") != 0) throw FileError{"服务器拒绝执行命令"};
            char buffer[8192];
            for (;;) {
                if (owner.stop) throw Cancelled{};
                if (Clock::now() >= deadline) throw FileError{"服务器命令超时，请核对目标文件"};
                keepAlive();
                const auto err = libssh2_channel_read_stderr(remote, buffer, sizeof(buffer));
                if (err < 0 && err != AGAIN) throw FileError{"读取服务器命令状态失败"};
                auto n = libssh2_channel_read(remote, buffer, sizeof(buffer));
                if (n > 0) {
                    if (output.size() < 8192) output.append(buffer, std::min<ssize_t>(n, 8192 - output.size()));
                    continue;
                }
                if (n < 0 && n != LIBSSH2_ERROR_EAGAIN) throw FileError{"读取服务器命令输出失败"};
                if (libssh2_channel_eof(remote)) {
                    if (call([&] { return libssh2_channel_wait_closed(remote); }, "归档结束状态超时") != 0)
                        throw FileError{"无法确认归档结果"};
                    exitCode = libssh2_channel_get_exit_status(remote);
                    ok = exitCode == 0;
                    if (!ok) errorText = "服务器命令失败";
                    break;
                }
                waitSocket(25);
            }
        } catch (FileError e) {
            errorText = e.message;
        }
        if (remote) {
            libssh2_channel_close(remote);
            libssh2_channel_free(remote);
        }
        for (char &ch : output) if (static_cast<unsigned char>(ch) < 32 || static_cast<unsigned char>(ch) >= 127) ch = ' ';
        std::string reply = "{\"done\":true,\"ok\":" + std::string(ok ? "true" : "false") +
            ",\"exit\":" + std::to_string(exitCode) + ",\"error\":" + quotedText(errorText) +
            ",\"output\":" + quotedText(output) + "}";
        std::lock_guard<std::mutex> lock(owner.mutex);
        owner.commandResult = std::move(reply);
        owner.commandQueued = false;
    }

    std::unique_ptr<Connection::Tunnel> tunnel;
    LIBSSH2_CHANNEL *forward = nullptr;
    std::string buffered;

    void endTunnel()
    {
        tunnel.reset();
        buffered.clear();
        if (forward) {
            retry([&] { return libssh2_channel_free(forward); }, "跳板关闭失败", true);
            forward = nullptr;
        }
        std::lock_guard<std::mutex> lock(owner.mutex);
        owner.jumpActive = false;
    }

    void forwardTurn()
    {
        if (!tunnel) {
            std::lock_guard<std::mutex> lock(owner.mutex);
            if (!owner.jump) return;
            tunnel = std::move(owner.jump);
        }
        if (!forward) {
            auto until = Clock::now() + 15s;
            for (;;) {
                check(until);
                forward = libssh2_channel_direct_tcpip(session, tunnel->host.c_str(), tunnel->port);
                if (forward) break;
                if (libssh2_session_last_errno(session) != AGAIN) { endTunnel(); return; }
                waitSocket();
            }
        }
        char bytes[32768];
        auto n = ::recv(tunnel->fd, bytes, sizeof(bytes), 0);
        if (!n || (n < 0 && errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK)) { endTunnel(); return; }
        auto until = Clock::now() + 20s;
        for (ssize_t sent = 0; sent < n;) {
            check(until);
            auto count = libssh2_channel_write(forward, bytes + sent, n - sent);
            if (count > 0) sent += count;
            else if (!count || count == AGAIN) waitSocket();
            else { endTunnel(); return; }
        }
        if (buffered.empty()) {
            auto count = libssh2_channel_read(forward, bytes, sizeof(bytes));
            if (count > 0) buffered.assign(bytes, count);
            else if (count != AGAIN && (count < 0 || libssh2_channel_eof(forward))) { endTunnel(); return; }
        }
        if (!buffered.empty()) {
            auto count = ::send(tunnel->fd, buffered.data(), buffered.size(), MSG_NOSIGNAL);
            if (count > 0) buffered.erase(0, count);
            else if (count < 0 && errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) endTunnel();
        }
    }

    void pump()
    {
        nextPing = Clock::now() + std::chrono::seconds(KEEPALIVE_SECONDS);
        while (!owner.stop) {
            forwardTurn();
            processFiles();
            processCommand();
            keepAlive();
            if (owner.filesOnly) {
                // Drive keepalive replies and channel close without consuming SFTP frames.
                LIBSSH2_POLLFD event{};
                event.type = LIBSSH2_POLLFD_CHANNEL;
                event.fd.channel = libssh2_sftp_get_channel(files);
                event.events = LIBSSH2_POLLFD_POLLIN;
                if (libssh2_poll(&event, 1, 50) < 0 || (event.revents & LIBSSH2_POLLFD_CHANNEL_CLOSED) ||
                    libssh2_channel_eof(event.fd.channel)) throw "SFTP 连接中断";
                if (event.revents & LIBSSH2_POLLFD_POLLIN) waitSocket(25);
                continue;
            }
            if (!terminalTurn(!tunnel)) return;
            if (tunnel) {
                pollfd events[2] = {{fd, POLLIN, 0}, {tunnel->fd, static_cast<short>(POLLIN | (buffered.empty() ? 0 : POLLOUT)), 0}};
                ::poll(events, 2, 5);
            }
        }
    }

    bool terminalTurn(bool idle)
    {
            char buffer[16384];
            auto target = size();
            if (target != current) {
                retry([&] { return libssh2_channel_request_pty_size(channel, target.first, target.second); },
                    "SSH 终端尺寸调整失败", true);
                current = target;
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
                return true;
            }
            if (libssh2_channel_eof(channel)) return false;
            if (n < 0 && n != AGAIN) throw "SSH 连接中断";
            if (idle && !sent) waitSocket(25);
            return true;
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
    jump.reset();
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
