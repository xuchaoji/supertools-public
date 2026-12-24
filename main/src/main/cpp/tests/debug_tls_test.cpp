// Standalone: c++ -std=c++17 tests/debug_tls_test.cpp -lssl -lcrypto -o /tmp/debug_tls_test
#include "../hdctools/debug_tls.h"
#include <cassert>
#include <cstdio>
using namespace DebugTls;

static void Test(Endpoint &server, X509 *root, int version, const char *sni, bool h2Only)
{
    Context ctx(SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
    assert(X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx.get()), root));
    SSL_CTX_set_verify(ctx.get(), SSL_VERIFY_PEER, nullptr);
    assert(SSL_CTX_set_max_proto_version(ctx.get(), version));
    Socket client(SSL_new(ctx.get()), SSL_free);
    SSL *c = client.get();
    SSL_set_connect_state(c);
    SSL_set_bio(c, BIO_new(BIO_s_mem()), BIO_new(BIO_s_mem()));
    if (sni) assert(SSL_set_tlsext_host_name(c, sni));
    assert(SSL_set1_host(c, "demo.test"));
    const unsigned char alpn[] = "\x02h2\x08http/1.1";
    assert(SSL_set_alpn_protos(c, alpn, h2Only ? 3 : sizeof(alpn) - 1) == 0);
    int id = server.Open("demo.test");
    assert(id);
    std::string received;
    auto feed = [&]() {
        char buf[11];
        while (BIO_ctrl_pending(SSL_get_wbio(c))) {
            int n = BIO_read(SSL_get_wbio(c), buf, sizeof(buf));
            assert(n > 0);
            Bytes enc, plain;
            if (!server.Read(id, buf, n, enc, plain)) return false;
            if (!enc.empty()) assert(BIO_write(SSL_get_rbio(c), enc.data(), enc.size()) == (int)enc.size());
            received.append(plain.begin(), plain.end());
        }
        return true;
    };
    bool accepted = true;
    for (int i = 0; i < 8 && !SSL_is_init_finished(c) && accepted; ++i) {
        int n = SSL_do_handshake(c);
        assert(n == 1 || SSL_get_error(c, n) == SSL_ERROR_WANT_READ);
        accepted = feed();
    }
    if (!sni || strcmp(sni, "demo.test") || h2Only) {
        assert(!accepted);
        server.Close(id);
        return;
    }
    assert(accepted && SSL_is_init_finished(c) && SSL_get_verify_result(c) == X509_V_OK);
    unsigned int len = 0;
    const unsigned char *proto = nullptr;
    SSL_get0_alpn_selected(c, &proto, &len);
    assert(len == 8 && !memcmp(proto, "http/1.1", len));
    X509 *leaf = SSL_get0_peer_certificate(c);
    Bytes cert(i2d_X509(leaf, nullptr));
    auto cur = cert.data();
    i2d_X509(leaf, &cur);
    assert(VerifyHost("demo.test", cert.data(), cert.size()));
    assert(!VerifyHost("sub.demo.test", cert.data(), cert.size()));
    cert.push_back(1);
    assert(!VerifyHost("demo.test", cert.data(), cert.size()));
    BIO *pem = BIO_new(BIO_s_mem());
    assert(PEM_write_bio_X509(pem, leaf));
    char *raw = nullptr;
    long plen = BIO_get_mem_data(pem, &raw);
    assert(VerifyHost("demo.test", (unsigned char *)raw, plen));
    BIO_free(pem);
    std::string req = "GET / HTTP/1.1\r\nHost: demo.test\r\n\r\n";
    assert(SSL_write(c, req.data(), req.size()) == (int)req.size());
    assert(feed() && received == req);
    Bytes resp(MAX_BYTES, 99), out;
    assert(server.Write(id, resp.data(), resp.size(), out));
    assert(BIO_write(SSL_get_rbio(c), out.data(), out.size()) == (int)out.size());
    unsigned char buf[16384];
    size_t count = 0;
    while (count < resp.size()) {
        int n = SSL_read(c, buf, sizeof(buf));
        assert(n > 0 && !memcmp(buf, resp.data() + count, n));
        count += n;
    }
    assert(server.Write(id, nullptr, 0, out) && !out.empty());
    assert(BIO_write(SSL_get_rbio(c), out.data(), out.size()) == (int)out.size());
    int n = SSL_read(c, buf, sizeof(buf));
    assert(SSL_get_error(c, n) == SSL_ERROR_ZERO_RETURN);
    server.Close(id);
    printf("%s handshake, ALPN, SAN DER+PEM, fragmented GET, 4MiB response, close_notify OK\n", SSL_get_version(c));
}

int main()
{
    Endpoint s;
    for (auto h : {"*.demo.test", "127.0.0.1", "foo.test,IP:127.0.0.1", "demo.test.", "-a.test", "a.example-", "localhost"})
        assert(!s.Ca(h));
    auto ca = *s.Ca("demo.test");
    assert(ca == *s.Ca("demo.test") && !s.Open("sub.demo.test"));
    const unsigned char *p = ca.data();
    Cert root(d2i_X509(nullptr, &p, ca.size()), X509_free);
    assert(root && X509_check_ca(root.get()) == 1 && !VerifyHost("demo.test", ca.data(), ca.size()));
    int ids[16];
    for (int &i : ids) { i = s.Open("demo.test"); assert(i); }
    assert(!s.Open("demo.test"));
    for (int i : ids) s.Close(i);
    Test(s, root.get(), TLS1_2_VERSION, "demo.test", false);
    Test(s, root.get(), TLS1_3_VERSION, "demo.test", false);
    Test(s, root.get(), TLS1_3_VERSION, "other.test", false);
    Test(s, root.get(), TLS1_3_VERSION, nullptr, false);
    Test(s, root.get(), TLS1_3_VERSION, "demo.test", true);
    int id = s.Open("demo.test");
    Bytes out;
    assert(*s.Ca("other.test") != ca && !s.Write(id, "a", 1, out) && !s.Open("demo.test"));
    s.Reset();
    assert(!s.Open("other.test") && *s.Ca("demo.test") != ca);
    puts("bad/missing SNI, h2-only rejected; CA isolation, reset and limits OK");
}
