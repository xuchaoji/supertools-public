#include "transport.h"
#include <cmath>
#include <cstring>
#include <map>
#include <array>
#include <napi/native_api.h>

namespace sshterm {
namespace {
constexpr size_t MAX_SESSIONS = 8;
constexpr size_t MAX_WRITE = 256 * 1024;

// Explicit close must not wait on DNS or require another JS poll. A single
// reaper joins cancelled workers outside the ArkTS thread. The fixed slots
// also count towards the limit while cancellation is still in progress.
struct Sessions {
    std::map<int64_t, std::unique_ptr<Connection>> active;
    std::array<int64_t, MAX_SESSIONS> closed;
    size_t cursor = 0;
    std::mutex mutex;
    std::condition_variable changed;
    std::array<std::unique_ptr<Connection>, MAX_SESSIONS> retired;
    size_t pending = 0;
    bool stopping = false;
    std::thread reaper;

    Sessions() { closed.fill(-1); }
    ~Sessions()
    {
        for (auto &item : active) item.second->cancel();
        {
            std::lock_guard<std::mutex> lock(mutex);
            stopping = true;
        }
        changed.notify_one();
        if (reaper.joinable()) reaper.join();
    }

    bool takeClosed(int64_t id)
    {
        for (auto &value : closed) {
            if (value == id) {
                value = -1;
                return true;
            }
        }
        return false;
    }

    void close(int64_t id)
    {
        auto it = active.find(id);
        if (it == active.end()) return;
        it->second->cancel();
        std::lock_guard<std::mutex> lock(mutex);
        retired[pending++] = std::move(it->second);
        active.erase(it);
        closed[cursor++ % MAX_SESSIONS] = id;
        changed.notify_one();
    }

    void reap()
    {
        std::unique_lock<std::mutex> lock(mutex);
        for (;;) {
            changed.wait(lock, [&] { return stopping || pending; });
            if (!pending) return;
            auto item = std::move(retired[0]);
            lock.unlock();
            item.reset();
            lock.lock();
            --pending;
            if (pending) retired[0] = std::move(retired[pending]);
        }
    }
};

int64_t number(napi_env env, napi_value value, double min, double max)
{
    double n = 0;
    if (napi_get_value_double(env, value, &n) != napi_ok || !std::isfinite(n) ||
        std::trunc(n) != n || n < min || n > max) throw "SSH 数字参数无效";
    return static_cast<int64_t>(n);
}

void read(napi_env env, napi_value value, Buffer &out, size_t limit, bool allowNul = false)
{
    size_t n = 0, copied = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &n) != napi_ok || n > limit) {
        throw "SSH 字符串参数无效或过长";
    }
    out.bytes.resize(n + 1);
    if (napi_get_value_string_utf8(env, value, out.bytes.data(), n + 1, &copied) != napi_ok || copied != n ||
        (!allowNul && std::memchr(out.data(), 0, n))) throw "SSH 字符串参数无效";
}

void start(Sessions &registry, int64_t id, std::string host, int port, bool filesOnly,
    std::string proxy = {}, int proxyPort = 0, int kind = 0, int64_t jumpId = -1,
    std::unique_ptr<Credentials> auth = nullptr)
{
    auto &sessions = registry.active;
    if (host.size() > 2 && host.front() == '[' && host.back() == ']') host = host.substr(1, host.size() - 2);
    if (host.empty() || host.find_first_of(" \t\r\n/@") != std::string::npos) throw "SSH 主机名无效";
    auto old = sessions.find(id);
    if (old != sessions.end()) {
        if (!old->second->finished()) throw "SSH 会话编号已在使用";
        sessions.erase(old);
    }
    // Reclaim abandoned closed sessions only when the registry is full.
    std::lock_guard<std::mutex> lock(registry.mutex);
    if (sessions.size() + registry.pending >= MAX_SESSIONS) {
        for (auto it = sessions.begin(); it != sessions.end(); ++it) {
            if (it->second->finished()) {
                sessions.erase(it);
                break;
            }
        }
    }
    if (sessions.size() + registry.pending >= MAX_SESSIONS) throw "SSH 连接数达到上限";
    if (!registry.reaper.joinable()) registry.reaper = std::thread(&Sessions::reap, &registry);
    auto connection = std::make_unique<Connection>();
    if (jumpId >= 0) {
        auto peer = sessions.find(jumpId);
        if (peer == sessions.end() || !connection->startVia(*peer->second, host, port, filesOnly))
            throw "跳板不可用或正忙";
    } else connection->start(std::move(host), port, filesOnly, std::move(proxy), proxyPort, kind, std::move(auth));
    sessions.emplace(id, std::move(connection));
    registry.takeClosed(id);
}

enum class Op { Start, StartFiles, StartProxy, StartJump, Auth, Answer, Write, Resize, Close, Poll, Sftp, SftpEx, SftpPoll, Progress, Control, Shell, ShellPoll, Relay };

template<Op op, size_t count> napi_value invoke(napi_env env, napi_callback_info info)
{
    try {
        napi_value args[count + 1]{};
        size_t argc = count + 1;
        void *context = nullptr;
        if (napi_get_cb_info(env, info, &argc, args, nullptr, &context) != napi_ok || argc != count || !context) {
            throw "SSH 参数数量无效";
        }
        auto &registry = *static_cast<Sessions *>(context);
        auto &sessions = registry.active;
        auto id = number(env, args[0], 0, 9007199254740991.0);
        auto it = sessions.find(id);
        Connection *conn = it == sessions.end() ? nullptr : it->second.get();
        napi_value result = nullptr;
        if constexpr (op == Op::Start || op == Op::StartFiles) {
            Buffer host;
            read(env, args[1], host, 1024);
            start(registry, id, host.data(), static_cast<int>(number(env, args[2], 1, 65535)), op == Op::StartFiles);
        } else if constexpr (op == Op::StartJump) {
            Buffer host;
            read(env, args[1], host, 253);
            start(registry, id, host.data(), static_cast<int>(number(env,args[2],1,65535)),
                number(env,args[3],0,1) == 1, {}, 0, 0, number(env,args[4],0,9007199254740991.0));
        } else if constexpr (op == Op::StartProxy) {
            Buffer host, proxy;
            read(env, args[1], host, 253);
            read(env, args[4], proxy, 253);
            std::unique_ptr<Credentials> auth;
            if constexpr (count == 9) {
                auth = std::make_unique<Credentials>();
                read(env, args[7], auth->user, 255);
                read(env, args[8], auth->password, 255);
            }
            start(registry, id, host.data(), static_cast<int>(number(env,args[2],1,65535)),
                number(env,args[3],0,1) == 1, proxy.data(), static_cast<int>(number(env,args[5],1,65535)),
                static_cast<int>(number(env,args[6],1,2)), -1, std::move(auth));
        } else if constexpr (op == Op::Close) {
            registry.close(id);
        } else if constexpr (op == Op::Poll) {
            auto event = conn ? conn->pollEvent() : std::string();
            if (!conn && registry.takeClosed(id)) event = "{\"type\":\"closed\",\"data\":\"\"}";
            if (conn && event.empty() && conn->finished()) {
                // The worker may have posted error/closed between the empty
                // read and the finished check. Drain first, then reclaim.
                event = conn->pollEvent();
                if (event.empty()) sessions.erase(it);
            }
            if (napi_create_string_utf8(env, event.data(), event.size(), &result) != napi_ok) throw "SSH 事件读取失败";
            return result;
        } else if constexpr (op == Op::Sftp || op == Op::SftpEx) {
            Buffer action, path, arg;
            read(env, args[1], action, 16);
            read(env, args[2], path, 4096);
            if constexpr (op == Op::SftpEx) read(env, args[3], arg, 4096);
            int fd = static_cast<int>(number(env, args[count - 1], -1, 2147483647));
            bool accepted = conn && conn->sftpEx(action.data(), path.data(), arg.data(), fd);
            if (napi_get_boolean(env, accepted, &result) != napi_ok) throw "SFTP 请求失败";
            return result;
        } else if constexpr (op == Op::Shell) {
            Buffer action;
            read(env, args[1], action, 4096);
            bool ok = conn && conn->shell(action.data());
            if (napi_get_boolean(env, ok, &result) != napi_ok) throw "无法启动服务器命令";
            return result;
        } else if constexpr (op == Op::ShellPoll) {
            auto reply = conn ? conn->shellPoll() : std::string();
            if (napi_create_string_utf8(env, reply.data(), reply.size(), &result) != napi_ok) throw "无法读取命令结果";
            return result;
        } else if constexpr (op == Op::Relay) {
            auto dst = sessions.find(number(env, args[1], 0, 9007199254740991.0));
            Buffer from, path;
            read(env, args[2], from, 4096);
            read(env, args[3], path, 4096);
            bool ok = conn && dst != sessions.end() && conn->relay(*dst->second, from.data(), path.data(),
                number(env, args[4], 0, 9007199254740991.0));
            if (napi_get_boolean(env, ok, &result) != napi_ok) throw "无法启动流式传送";
            return result;
        } else if constexpr (op == Op::Progress) {
            auto reply = conn ? conn->transferStatus() : std::string();
            if (napi_create_string_utf8(env, reply.data(), reply.size(), &result) != napi_ok) throw "无法获取进度";
            return result;
        } else if constexpr (op == Op::Control) {
            bool ok = conn && conn->transferControl(static_cast<int>(number(env, args[1], 0, 2)));
            if (napi_get_boolean(env, ok, &result) != napi_ok) throw "无法控制传输";
            return result;
        } else if constexpr (op == Op::SftpPoll) {
            auto reply = conn ? conn->sftpPoll() : std::string("{\"error\":\"SSH 连接已关闭\",\"path\":\"\",\"entries\":[]}");
            if (napi_create_string_utf8(env, reply.data(), reply.size(), &result) != napi_ok) throw "SFTP 结果读取失败";
            return result;
        } else if (!conn) {
            throw "SSH 会话不存在";
        } else if constexpr (op == Op::Auth) {
            auto credentials = std::make_unique<Credentials>();
            read(env, args[1], credentials->user, 1024);
            read(env, args[2], credentials->password, 16384);
            read(env, args[3], credentials->key, 256 * 1024);
            if (!credentials->user.size()) throw "SSH 用户名不能为空";
            if (!conn->authenticate(std::move(credentials))) throw "SSH 会话未等待指纹确认";
        } else if constexpr (op == Op::Answer) {
            auto value = std::make_unique<Buffer>();
            read(env, args[2], *value, 4096);
            auto ticket = static_cast<int>(number(env, args[1], 1, 2147483647));
            if (!conn->answer(ticket, std::move(value))) throw "SSH 交互认证请求已失效";
        } else if constexpr (op == Op::Write) {
            auto input = std::make_unique<Buffer>();
            read(env, args[1], *input, MAX_WRITE, true);
            if (!conn->enqueue(std::move(input))) throw "SSH 终端未就绪或发送队列已满";
        } else if constexpr (op == Op::Resize) {
            conn->resize(static_cast<int>(number(env, args[1], 1, 65535)),
                static_cast<int>(number(env, args[2], 1, 65535)));
        }
        napi_get_undefined(env, &result);
        return result;
    } catch (const char *error) {
        napi_throw_error(env, nullptr, error);
    } catch (...) {
        napi_throw_error(env, nullptr, "SSH 操作失败");
    }
    return nullptr;
}

void cleanup(void *data)
{
    delete static_cast<Sessions *>(data);
}

napi_value init(napi_env env, napi_value exports)
{
    // NAPI callbacks are serialized on their owning ArkTS environment. Never
    // share the registry (or an id namespace) between independent runtimes.
    auto *sessions = new (std::nothrow) Sessions;
    if (!sessions || napi_add_env_cleanup_hook(env, cleanup, sessions) != napi_ok) {
        delete sessions;
        napi_throw_error(env, nullptr, "SSH 模块初始化失败");
        return nullptr;
    }
    napi_property_descriptor properties[] = {
        {"start", nullptr, invoke<Op::Start, 3>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"startFiles", nullptr, invoke<Op::StartFiles, 3>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"startProxy", nullptr, invoke<Op::StartProxy, 7>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"startAuthProxy", nullptr, invoke<Op::StartProxy, 9>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"startJump", nullptr, invoke<Op::StartJump, 5>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"auth", nullptr, invoke<Op::Auth, 4>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"answer", nullptr, invoke<Op::Answer, 3>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"write", nullptr, invoke<Op::Write, 2>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"resize", nullptr, invoke<Op::Resize, 3>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"close", nullptr, invoke<Op::Close, 1>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"poll", nullptr, invoke<Op::Poll, 1>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"sftp", nullptr, invoke<Op::Sftp, 4>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"sftpEx", nullptr, invoke<Op::SftpEx, 5>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"sftpPoll", nullptr, invoke<Op::SftpPoll, 1>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"transferStatus", nullptr, invoke<Op::Progress, 1>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"transferControl", nullptr, invoke<Op::Control, 2>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"relay", nullptr, invoke<Op::Relay, 5>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"shell", nullptr, invoke<Op::Shell, 2>, nullptr, nullptr, nullptr, napi_default, sessions},
        {"shellPoll", nullptr, invoke<Op::ShellPoll, 1>, nullptr, nullptr, nullptr, napi_default, sessions},
    };
    if (napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties) != napi_ok) {
        napi_throw_error(env, nullptr, "SSH 模块注册失败");
        return nullptr;
    }
    return exports;
}
} // namespace
} // namespace sshterm

extern "C" __attribute__((constructor)) void RegisterSshTermModule()
{
    static napi_module module{};
    module.nm_version = 1;
    module.nm_register_func = sshterm::init;
    module.nm_modname = "sshterm";
    napi_module_register(&module);
}
