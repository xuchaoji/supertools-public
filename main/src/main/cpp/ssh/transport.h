#pragma once

#include <atomic>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace sshterm {
// Allocate directly into final buffers (including a terminating NUL). Do not
// copy or move short strings containing passwords through the command queue.
struct Buffer {
    std::vector<char> bytes;
    Buffer() = default;
    Buffer(const Buffer &) = delete;
    Buffer &operator=(const Buffer &) = delete;
    ~Buffer();
    size_t size() const { return bytes.empty() ? 0 : bytes.size() - 1; }
    const char *data() const { return bytes.empty() ? "" : bytes.data(); }
};
struct Credentials {
    Buffer user, password, key;
};

// Only the worker touches libssh2 and its socket. The caller owns the thread
// until completion (or environment teardown); cancel never joins on the UI.
class Connection {
public:
    void start(std::string host, int port, bool filesOnly = false, std::string proxy = {}, int proxyPort = 0,
        int kind = 0, std::unique_ptr<Credentials> proxyAuth = nullptr);
    ~Connection();
    void cancel();
    bool finished() const { return done.load(); }
    bool authenticate(std::unique_ptr<Credentials> credentials);
    bool answer(int id, std::unique_ptr<Buffer> value);
    bool enqueue(std::unique_ptr<Buffer> input);
    void resize(int cols, int rows);
    std::string pollEvent();
    bool sftp(std::string op, std::string path, int fd);
    bool sftpEx(std::string op, std::string path, std::string arg, int fd);
    std::string sftpPoll();
    std::string transferStatus();
    bool transferControl(int command);
    bool relay(Connection &target, std::string from, std::string staging, int64_t length);
    bool shell(std::string command);
    std::string shellPoll();
    bool startVia(Connection &gateway, std::string host, int port, bool onlyFiles);

private:
    friend class Worker;
    struct Request {
        std::string op, path, arg;
        int fd = -1;
        int64_t length = 0;
        ~Request();
    };
    std::unique_ptr<Request> pending;
    bool transferring = false;
    bool streaming = false;
    std::atomic<int> control{0}; // 0 run, 1 pause, 2 cancel
    std::atomic<int64_t> completedBytes{0}, totalBytes{0};
    bool filesOnly = false;
    std::string proxyHost;
    std::unique_ptr<Credentials> proxyAuth;
    int proxyPort = 0, proxyKind = 0;
    struct Tunnel {
        int fd = -1, port = 0;
        std::string host;
        ~Tunnel();
    };
    int inbound = -1;
    bool jumpActive = false;
    std::unique_ptr<Tunnel> jump;
    std::string result;
    std::string pendingCommand, commandResult;
    bool commandQueued = false;
    enum class Phase { Connecting, AwaitApproval, Authenticating, Challenge, Ready, Closed };
    struct Event {
        std::string type, data;
        bool restartable = true;
    };
    std::mutex mutex;
    std::condition_variable changed;
    std::atomic<bool> stop{false}, done{false};
    Phase phase = Phase::Connecting;
    std::deque<Event> events;
    size_t eventBytes = 0;
    bool discardContinuation = false;
    std::deque<std::unique_ptr<Buffer>> inputs;
    size_t inputBytes = 0;
    std::unique_ptr<Credentials> credentials;
    int challengeId = 0;
    bool echo = false;
    std::unique_ptr<Buffer> response;
    std::pair<int, int> dimensions{80, 24};
    std::thread thread;

    void emit(const char *type, std::string data = {}, bool restartable = true);
    void run(const std::string &host, int port);
};
} // namespace sshterm
