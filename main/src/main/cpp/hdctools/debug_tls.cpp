#include "napi/native_api.h"
#include "debug_tls.h"

namespace {
using namespace DebugTls;
thread_local Endpoint endpoint;

napi_value Error(napi_env env, const char *message)
{
    napi_throw_error(env, "DEBUG_TLS", message);
    return nullptr;
}

napi_value Buffer(napi_env env, const Bytes &bytes)
{
    void *data = nullptr;
    napi_value result = nullptr;
    if (napi_create_arraybuffer(env, bytes.size(), &data, &result) != napi_ok) return nullptr;
    if (!bytes.empty()) std::memcpy(data, bytes.data(), bytes.size());
    return result;
}

enum class Op { Create, Load, Expires, Reset, Open, VerifyHost, Read, Write, Close };

template<Op op>
napi_value Call(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value args[2]{}, result = nullptr;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok ||
        napi_get_undefined(env, &result) != napi_ok) return Error(env, "Invalid TLS invocation");
    if (op == Op::Reset) {
        endpoint.Reset();
        return result;
    }
    if (op == Op::Create) {
        Material secret;
        void *copy = nullptr;
        if (!Create(secret) || napi_create_arraybuffer(env, secret.size, &copy, &result) != napi_ok || !copy)
            return Error(env, "Cannot create debug CA");
        std::memcpy(copy, secret.data, secret.size);
        return result;
    }
    if (op == Op::Expires) {
        if (napi_create_double(env, static_cast<double>(endpoint.Expires()), &result) != napi_ok)
            return Error(env, "Cannot read debug CA expiry");
        return result;
    }
    if (!argc) return Error(env, "Missing TLS argument");
    void *data = nullptr;
    size_t size = 0;
    if (op == Op::Load) {
        if (napi_get_arraybuffer_info(env, args[0], &data, &size) != napi_ok) return Error(env, "Expected CA material");
        const Bytes *cert = endpoint.Load(static_cast<const unsigned char *>(data), size);
        if (!cert || !(result = Buffer(env, *cert))) return Error(env, "Invalid debug CA material");
        return result;
    }
    if (op == Op::Read || op == Op::Write || op == Op::VerifyHost) {
        if (argc < 2 || napi_get_arraybuffer_info(env, args[1], &data, &size) != napi_ok ||
            size > MAX_BYTES || (size && !data)) return Error(env, "Expected ArrayBuffer up to 4 MiB");
    }
    if (op == Op::Open || op == Op::VerifyHost) {
        char raw[256]{};
        size_t len = 0;
        if (napi_get_value_string_utf8(env, args[0], raw, sizeof(raw), &len) != napi_ok || len > 253)
            return Error(env, "Invalid debug domain");
        std::string host(raw, len);
        if (op == Op::VerifyHost) {
            bool valid = VerifyHost(host, static_cast<const unsigned char *>(data), size);
            if (napi_get_boolean(env, valid, &result) != napi_ok) return Error(env, "Certificate check failed");
        } else {
            int id = endpoint.Open(host);
            if (!id) return Error(env, "TLS endpoint unavailable, unauthorized domain or session limit");
            if (napi_create_int32(env, id, &result) != napi_ok) {
                endpoint.Close(id);
                return Error(env, "Cannot allocate TLS handle");
            }
        }
        return result;
    }
    double handle = 0;
    if (napi_get_value_double(env, args[0], &handle) != napi_ok || !(handle >= 1 && handle <= INT_MAX) ||
        handle != static_cast<int>(handle)) return Error(env, "Invalid TLS handle");
    int id = static_cast<int>(handle);
    if (op == Op::Close) {
        endpoint.Close(id);
        return result;
    }
    Bytes encrypted, plain;
    if (op == Op::Read) {
        if (endpoint.Read(id, data, size, encrypted, plain) && napi_create_array_with_length(env, 2, &result) == napi_ok) {
            napi_value out = Buffer(env, encrypted), decoded = Buffer(env, plain);
            if (out && decoded && napi_set_element(env, result, 0, out) == napi_ok &&
                napi_set_element(env, result, 1, decoded) == napi_ok) return result;
        }
    } else if (endpoint.Write(id, data, size, encrypted) && (result = Buffer(env, encrypted))) {
        return result;
    }
    endpoint.Close(id);
    return Error(env, "Debug TLS handshake or data transfer failed");
}
} // namespace

napi_value RegisterDebugTls(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"debugCreate", nullptr, Call<Op::Create>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugLoad", nullptr, Call<Op::Load>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugExpires", nullptr, Call<Op::Expires>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugOpen", nullptr, Call<Op::Open>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugVerifyHost", nullptr, Call<Op::VerifyHost>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugRead", nullptr, Call<Op::Read>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugWrite", nullptr, Call<Op::Write>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugClose", nullptr, Call<Op::Close>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"debugReset", nullptr, Call<Op::Reset>, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    if (napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc) != napi_ok)
        return Error(env, "Cannot register debug TLS");
    return exports;
}
