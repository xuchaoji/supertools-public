#pragma once

#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#include <chrono>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace DebugTls {
using Bytes = std::vector<unsigned char>;
using Cert = std::unique_ptr<X509, decltype(&X509_free)>;
using Key = std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)>;
using Context = std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)>;
using Socket = std::unique_ptr<SSL, decltype(&SSL_free)>;
using Clock = std::chrono::steady_clock;
constexpr size_t MAX_BYTES = 4 * 1024 * 1024;

inline bool ValidHost(const std::string &host)
{
    if (host.empty() || host.size() > 253 || host.find('.') == std::string::npos) return false;
    size_t label = 0;
    char prev = 0;
    bool alpha = false;
    for (char c : host) {
        if (c == '.') {
            if (!label || prev == '-') return false;
            label = 0;
            alpha = false;
        } else {
            if (c >= 'a' && c <= 'z') alpha = true;
            else if (!(c >= '0' && c <= '9') && !(c == '-' && label)) return false;
            if (++label > 63) return false;
        }
        prev = c;
    }
    return alpha && prev != '-';
}

// Additional SAN check only. The caller must also validate the upstream trust chain.
inline bool VerifyHost(const std::string &host, const unsigned char *data, size_t size)
{
    if (!ValidHost(host) || !data || !size || size > MAX_BYTES) return false;
    ERR_clear_error();
    Cert cert(nullptr, X509_free);
    if (*data == 0x30) {
        auto cursor = data;
        cert.reset(d2i_X509(nullptr, &cursor, size));
        if (cursor != data + size) return false;
    } else {
        std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_mem_buf(data, size), BIO_free);
        if (bio) cert.reset(PEM_read_bio_X509(bio.get(), nullptr, nullptr, nullptr));
    }
    return cert && X509_check_host(cert.get(), host.data(), host.size(),
        X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS | X509_CHECK_FLAG_NEVER_CHECK_SUBJECT, nullptr) == 1;
}

inline bool Extension(X509 *cert, X509 *issuer, int nid, const std::string &value)
{
    X509V3_CTX ctx{};
    X509V3_set_ctx(&ctx, issuer, cert, nullptr, nullptr, 0);
    std::unique_ptr<X509_EXTENSION, decltype(&X509_EXTENSION_free)> ext(
        X509V3_EXT_conf_nid(nullptr, &ctx, nid, value.c_str()), X509_EXTENSION_free);
    return ext && X509_add_ext(cert, ext.get(), -1) == 1;
}

inline bool Issue(X509 *cert, EVP_PKEY *key, X509 *issuer, EVP_PKEY *signer, const std::string &host)
{
    const bool root = issuer == cert;
    uint64_t serial = 0;
    const std::string name = root ? "SuperTools Temporary Debug CA" : (host.size() <= 64 ? host : "SuperTools Local Debug");
    return cert && key && RAND_bytes(reinterpret_cast<unsigned char *>(&serial), sizeof(serial)) == 1 &&
        ASN1_INTEGER_set_uint64(X509_get_serialNumber(cert), serial | 1) && X509_set_version(cert, 2) &&
        X509_gmtime_adj(X509_getm_notBefore(cert), -60) && X509_gmtime_adj(X509_getm_notAfter(cert), 86400) &&
        X509_set_pubkey(cert, key) && X509_NAME_add_entry_by_NID(X509_get_subject_name(cert), NID_commonName,
            MBSTRING_ASC, reinterpret_cast<const unsigned char *>(name.data()), name.size(), -1, 0) &&
        X509_set_issuer_name(cert, X509_get_subject_name(issuer)) &&
        Extension(cert, issuer, NID_basic_constraints, root ? "critical,CA:TRUE,pathlen:0" : "critical,CA:FALSE") &&
        Extension(cert, issuer, NID_key_usage, root ? "critical,keyCertSign,cRLSign" : "critical,digitalSignature") &&
        Extension(cert, issuer, NID_subject_key_identifier, "hash") &&
        (root || (Extension(cert, issuer, NID_authority_key_identifier, "keyid:always") &&
            Extension(cert, issuer, NID_ext_key_usage, "serverAuth") &&
            Extension(cert, issuer, NID_subject_alt_name, "DNS:" + host))) && X509_sign(cert, signer, EVP_sha256()) > 0;
}

class Endpoint {
    Context ctx{nullptr, SSL_CTX_free};
    std::map<int, Socket> sockets;
    std::string host;
    Bytes der;
    Clock::time_point expiry{};
    int lastId = 0;

    static int CheckSni(SSL *ssl, int *alert, void *arg)
    {
        const char *sni = SSL_get_servername(ssl, TLSEXT_NAMETYPE_host_name);
        if (sni && OPENSSL_strcasecmp(sni, static_cast<Endpoint *>(arg)->host.c_str()) == 0) return SSL_TLSEXT_ERR_OK;
        *alert = SSL_AD_UNRECOGNIZED_NAME;
        return SSL_TLSEXT_ERR_ALERT_FATAL;
    }

    static int SelectHttp(SSL *, const unsigned char **out, unsigned char *length,
        const unsigned char *in, unsigned int size, void *)
    {
        static const unsigned char http[] = "\x08http/1.1";
        unsigned char *chosen = nullptr;
        if (SSL_select_next_proto(&chosen, length, http, sizeof(http) - 1, in, size) != OPENSSL_NPN_NEGOTIATED)
            return SSL_TLSEXT_ERR_ALERT_FATAL;
        *out = chosen;
        return SSL_TLSEXT_ERR_OK;
    }

    bool Active()
    {
        if (ctx && (Clock::now() >= expiry || X509_cmp_current_time(X509_get0_notAfter(SSL_CTX_get0_certificate(ctx.get()))) <= 0))
            Reset();
        return !!ctx;
    }

    SSL *Get(int id)
    {
        if (!Active()) return nullptr;
        auto it = sockets.find(id);
        return it == sockets.end() ? nullptr : it->second.get();
    }

    static bool Drain(SSL *ssl, Bytes &encrypted)
    {
        BIO *out = SSL_get_wbio(ssl);
        size_t n = BIO_ctrl_pending(out);
        if (n > MAX_BYTES + 65536) return false;
        encrypted.resize(n);
        return !n || BIO_read(out, encrypted.data(), n) == static_cast<int>(n);
    }

public:
    Endpoint() = default;
    Endpoint(const Endpoint &) = delete;
    Endpoint &operator=(const Endpoint &) = delete;

    void Reset()
    {
        sockets.clear();
        ctx.reset();
        host.clear();
        der.clear();
    }

    const Bytes *Ca(const std::string &domain)
    {
        if (!ValidHost(domain)) return nullptr;
        if (Active() && domain == host) return &der;
        Reset();
        ERR_clear_error();
        // The signing key dies on return. There is no API to sign another SAN or export either key.
        Key signer(EVP_EC_gen("prime256v1"), EVP_PKEY_free), key(EVP_EC_gen("prime256v1"), EVP_PKEY_free);
        Cert root(X509_new(), X509_free), leaf(X509_new(), X509_free);
        Context next(SSL_CTX_new(TLS_server_method()), SSL_CTX_free);
        if (!next || !Issue(root.get(), signer.get(), root.get(), signer.get(), domain) ||
            !Issue(leaf.get(), key.get(), root.get(), signer.get(), domain) ||
            !SSL_CTX_set_min_proto_version(next.get(), TLS1_2_VERSION) ||
            !SSL_CTX_use_certificate(next.get(), leaf.get()) || !SSL_CTX_use_PrivateKey(next.get(), key.get()) ||
            !SSL_CTX_check_private_key(next.get()) || !SSL_CTX_set_tlsext_servername_callback(next.get(), CheckSni) ||
            !SSL_CTX_set_tlsext_servername_arg(next.get(), this) || !SSL_CTX_set_num_tickets(next.get(), 0)) return nullptr;
        SSL_CTX_set_options(next.get(), SSL_OP_NO_RENEGOTIATION | SSL_OP_NO_TICKET | SSL_OP_NO_COMPRESSION);
        SSL_CTX_set_session_cache_mode(next.get(), SSL_SESS_CACHE_OFF);
        SSL_CTX_set_alpn_select_cb(next.get(), SelectHttp, nullptr);
        int size = i2d_X509(root.get(), nullptr);
        if (size <= 0) return nullptr;
        der.resize(size);
        auto cursor = der.data();
        if (i2d_X509(root.get(), &cursor) != size) return nullptr;
        host = domain;
        expiry = Clock::now() + std::chrono::hours(24);
        ctx = std::move(next);
        return &der;
    }

    int Open(const std::string &domain)
    {
        if (!Active() || domain != host || sockets.size() >= 16 || lastId == INT_MAX) return 0;
        Socket ssl(SSL_new(ctx.get()), SSL_free);
        if (!ssl) return 0;
        SSL_set_bio(ssl.get(), BIO_new(BIO_s_mem()), BIO_new(BIO_s_mem()));
        if (!SSL_get_rbio(ssl.get()) || !SSL_get_wbio(ssl.get())) return 0;
        SSL_set_accept_state(ssl.get());
        sockets.emplace(++lastId, std::move(ssl));
        return lastId;
    }

    void Close(int id) { sockets.erase(id); }

    bool Read(int id, const void *data, size_t size, Bytes &encrypted, Bytes &plain)
    {
        SSL *ssl = Get(id);
        if (!ssl || size > MAX_BYTES) return false;
        BIO *in = SSL_get_rbio(ssl);
        if (BIO_ctrl_pending(in) + size > MAX_BYTES + 65536 ||
            (size && BIO_write(in, data, size) != static_cast<int>(size))) return false;
        unsigned char buf[16384];
        for (;;) {
            ERR_clear_error();
            int n = SSL_read(ssl, buf, sizeof(buf)); // Drives the handshake, including fragmented ClientHello.
            if (n <= 0) {
                int err = SSL_get_error(ssl, n);
                if (err != SSL_ERROR_WANT_READ && err != SSL_ERROR_ZERO_RETURN) return false;
                return Drain(ssl, encrypted);
            }
            if (plain.size() + n > MAX_BYTES + sizeof(buf)) return false;
            plain.insert(plain.end(), buf, buf + n);
        }
    }

    bool Write(int id, const void *data, size_t size, Bytes &encrypted)
    {
        SSL *ssl = Get(id);
        if (!ssl || !SSL_is_init_finished(ssl) || size > MAX_BYTES) return false;
        ERR_clear_error();
        if (size ? SSL_write(ssl, data, size) != static_cast<int>(size) : SSL_shutdown(ssl) < 0) return false;
        return Drain(ssl, encrypted);
    }
};
} // namespace DebugTls
