#include "transport.h"
#include <cassert>
#include <fcntl.h>
#include <fstream>
#include <iostream>
#include <sys/stat.h>
#include <unistd.h>
using namespace sshterm;
using namespace std;
int main(int argc, char **argv) {
    if (argc < 4 || !getenv("TEST_SFTP_PW")) return 2;
    bool only = argc > 4;
    Connection c;
    const int kind = getenv("TEST_PROXY") ? atoi(getenv("TEST_PROXY")) : 0;
    if (kind) {
        std::unique_ptr<Credentials> proxy;
        if (getenv("TEST_AUTH_PROXY")) {
            proxy = make_unique<Credentials>();
            proxy->user.bytes = {'u',0};
            proxy->password.bytes = {'a',':','b',0};
        }
        c.start("fixture.invalid", 22, only, "127.0.0.1", atoi(argv[1]), kind, std::move(proxy));
    }
    else c.start("127.0.0.1", atoi(argv[1]), only);
    auto event = [&](string type) {
        for (int i = 0; i < 1000; i++) {
            string s = c.pollEvent();
            if (s.find("\"type\":\"" + type + "\"") != string::npos)
                return s;
            if (s.size())
                cerr << s << endl;
            usleep(10000);
        }
        abort();
    };
    assert(event("fingerprint").find(argv[2]) != string::npos);
    auto auth = make_unique<Credentials>();
    auth->user.bytes = {'t', 0};
    string pw = getenv("TEST_SFTP_PW");
    auth->password.bytes.assign(pw.begin(), pw.end());
    auth->password.bytes.push_back(0);
    assert(c.authenticate(move(auth)));
    event("ready");
    if (getenv("TEST_RELAY")) {
        Connection other;
        other.start("127.0.0.1", atoi(argv[1]), true);
        bool ready = false;
        for (int i=0; i<1200 && !ready; ++i) {
            auto msg = other.pollEvent();
            if (msg.find("\"type\":\"fingerprint\"") != string::npos) {
                assert(msg.find(getenv("JUMP_FINGERPRINT")) != string::npos);
                auto auth2 = make_unique<Credentials>();
                auth2->user.bytes = {'t',0};
                auth2->password.bytes.assign(pw.begin(),pw.end());
                auth2->password.bytes.push_back(0);
                assert(other.authenticate(std::move(auth2)));
            }
            ready = msg.find("\"type\":\"ready\"") != string::npos;
            usleep(10000);
        }
        assert(ready);
        string root=argv[3], input=root+"/input", dest=root+"/.sftp-u12345678901234567890123456789012.part";
        assert(!c.relay(c,input,dest,2097163));
        assert(!c.relay(other,input,root+"/unsafe",2097163));
        for(int pass=0; pass<3; pass++) {
            string file=dest;file[root.size()+8]=static_cast<char>('1'+pass);
            assert(c.relay(other,input,file,pass==1 ? 42 : 2097163));
            if(pass==2) assert(other.transferControl(2));
            string a,b;
            for(int i=0;i<3000 && (a.empty()||b.empty());++i){
                if(a.empty()) a=c.sftpPoll();
                if(b.empty()) b=other.sftpPoll();
                usleep(10000);
            }
            assert(!a.empty() && !b.empty());
            bool success = a.find("\"error\":\"\"")!=string::npos && b.find("\"error\":\"\"")!=string::npos;
            assert(success == (pass==0));
        }
        c.cancel();other.cancel();return 0;
    }
    if (!only && getenv("TEST_JUMP")) {
        Connection nested;
        assert(nested.startVia(c, "fixture.invalid", 22, true));
        Connection duplicate;
        assert(!duplicate.startVia(c, "fixture.invalid", 22, true));
        bool ready = false;
        for (int i = 0; i < 1800 && !ready; ++i) {
            const auto msg = nested.pollEvent();
            if (msg.find("\"type\":\"fingerprint\"") != string::npos) {
                assert(msg.find(getenv("JUMP_FINGERPRINT")) != string::npos);
                auto inner = make_unique<Credentials>();
                inner->user.bytes = {'t',0};
                inner->password.bytes.assign(pw.begin(),pw.end());
                inner->password.bytes.push_back(0);
                assert(nested.authenticate(std::move(inner)));
            }
            if (msg.find("\"type\":\"error\"") != string::npos) cerr << msg << endl;
            ready = msg.find("\"type\":\"ready\"") != string::npos;
            usleep(10000);
        }
        assert(ready && nested.sftp("list", ".", -1));
        string response;
        for (int i=0; i<500 && response.empty(); ++i) {
            response = nested.sftpPoll(); usleep(10000);
        }
        assert(response.find("\"error\":\"\"") != string::npos);
        nested.cancel();
        cout << "Jump host inner fingerprint and SFTP OK" << endl;
        c.cancel();
        return 0;
    }
    auto op = [&](string cmd, string path, int fd = -1, bool ok = true) {
        assert(c.sftp(cmd, path, fd));
        if (fd >= 0)
            close(fd);
        assert(!c.sftp("list", ".", -1));
        for (int i = 0; i < 2500; i++) {
            auto s = c.sftpPoll();
            if (s.size()) {
                cout << cmd << " " << s << endl;
                assert((s.find("\"error\":\"\"") != string::npos) == ok);
                return s;
            }
            usleep(10000);
        }
        abort();
    };
    string dir = argv[3];
    string path = dir + "/测试 #1";
    string file = path + "/文件 %.bin";
    op("list", ".");
    op("mkdir", path);
    op("list", dir);
    // Pause before accepting bytes, then check that the terminal remains interactive.
    int paused = open("input", O_RDONLY);
    assert(c.sftp("upload", path + "/paused", paused));
    close(paused);
    assert(c.transferControl(1));
    usleep(150000);
    assert(c.transferStatus().find("\"control\":1") != string::npos);
    if (!only) {
        auto echo = make_unique<Buffer>();
        echo->bytes = {'p', 0};
        assert(c.enqueue(move(echo)));
        event("data");
    }
    assert(c.transferControl(0));
    string finished;
    for (int i = 0; i < 2500 && finished.empty(); ++i) {
        usleep(10000);
        finished = c.sftpPoll();
    }
    assert(finished.find("\"error\":\"\"") != string::npos);
    assert(c.transferStatus().empty());
    assert(!unlink((path + "/paused").c_str()));
    paused = open("input", O_RDONLY);
    assert(c.sftp("upload", path + "/cancel", paused));
    close(paused);
    assert(c.transferControl(2));
    finished.clear();
    for (int i = 0; i < 1000 && finished.empty(); ++i) {
        usleep(10000);
        finished = c.sftpPoll();
    }
    assert(finished.find("已取消") != string::npos);
    assert(access((path + "/cancel").c_str(), F_OK) != 0);
    op("upload", file, open("input", O_RDONLY));
    op("upload", file, open("input", O_RDONLY), false);
    assert(op("list", path).find("文件 %.bin") != string::npos);
    op("download", file, open("output", O_WRONLY | O_CREAT | O_EXCL, 0600));
    op("list", dir + "/missing", -1, false);
    auto ex = [&](string cmd, string target, string arg = "", int fd = -1, bool ok = true) {
        assert(c.sftpEx(cmd, target, arg, fd));
        if (fd >= 0)
            close(fd);
        for (int i = 0; i < 3000; i++) {
            auto s = c.sftpPoll();
            if (s.empty()) {
                usleep(10000);
                continue;
            }
            cout << cmd << " " << s << endl;
            assert((s.find("\"error\":\"\"") != string::npos) == ok);
            return s;
        }
        abort();
    };
    auto digest = [](string s) {
        auto at = s.find("\"digest\":\"");
        assert(at != string::npos);
        return s.substr(at + 10, 64);
    };
    string name = path + "/脚本.sh";
    auto pairHash = ex("digest", file, "sha256", open("input", O_RDONLY));
    const auto localDigest = digest(pairHash);
    assert(pairHash.find("\"data\":\"" + localDigest + "\"") != string::npos);
    {
        fstream changed("output", ios::in | ios::out | ios::binary);
        char b;
        changed.read(&b,1);
        changed.seekp(0);
        changed.put(b ^ 1);
        changed.flush();
        auto mismatch = ex("digest", file, "sha256", open("output", O_RDONLY));
        assert(digest(mismatch) != localDigest && mismatch.find(localDigest) != string::npos);
        changed.seekp(0);
        changed.put(b);
    }
    assert(ex("space", path).find("\"capacity\":0,") == string::npos);
    const string tail = ex("range", file, "tail");
    assert(tail.find("\"offset\":2031627") != string::npos);
    assert(tail.size() < 90000);
    assert(ex("range", file, "2097163").find("\"data\":\"\"") != string::npos);
    assert(!c.sftpEx("range", file, "-1", -1));
    string partial = path + "/.sftp-u0123456789abcdef0123456789abcdef.part";
    auto prefix = [](const string &dest, bool wrong) {
        vector<char> bytes(53001);
        ifstream("input", ios::binary).read(bytes.data(), bytes.size());
        if (wrong) bytes[1234] ^= 1;
        ofstream(dest, ios::binary).write(bytes.data(), bytes.size());
    };
    prefix(partial, true);
    ex("upload", partial, "resume", open("input", O_RDONLY), false);
    struct stat sizeCheck{};
    assert(!stat(partial.c_str(), &sizeCheck) && sizeCheck.st_size == 53001);
    prefix(partial, false);
    ex("upload", partial, "resume", open("input", O_RDONLY));
    prefix("continued", true);
    ex("download", partial, "resume", open("continued", O_RDWR), false);
    prefix("continued", false);
    ex("download", partial, "resume", open("continued", O_RDWR));
    ex("unlink", partial);
    ex("touch", name);
    ex("touch", name, "", -1, false);
    ex("chmod", name, "0750");
    ex("stat", name);
    string orig = digest(ex("readEdit", name, "", open("empty", O_WRONLY | O_CREAT | O_EXCL, 0600)));
    assert(orig == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    ofstream("edited") << "#!/bin/sh\r\necho '中文'\r\n";
    auto save = [&](string sha, bool success) {
        return ex("saveEdit", name, sha, open("edited", O_RDONLY), success);
    };
    auto sha = digest(save(orig, true));
    struct stat st{};
    assert(!stat(name.c_str(), &st) && (st.st_mode & 0777) == 0750);
    assert(digest(ex("readEdit", name, "", open("readback", O_WRONLY | O_CREAT | O_EXCL, 0600))) == sha);
    ofstream(name) << "OTHER";
    assert(save(sha, false).find("\"conflict\":true") != string::npos);
    string verify;
    ifstream(name) >> verify;
    assert(verify == "OTHER");
    ex("copy", name, name + "2");
    ex("copy", name, name + "2", -1, false);
    ex("rename", name + "2", name + "3");
    ex("rename", name + "3", name, -1, false);
    string replacePart = path + "/.sftp-u11111111111111111111111111111111.part";
    ex("copy", name, replacePart);
    ex("chmod", name + "3", "0750");
    assert(!c.sftpEx("replace", name + "3", name + "2", -1));
    ex("replace", replacePart, name + "3");
    assert(!stat((name + "3").c_str(), &st) && (st.st_mode & 0777) == 0750);
    assert(access(replacePart.c_str(), F_OK) != 0);
    assert(!symlink(name.c_str(), (name + "-link").c_str()));
    assert(op("list", path).find("脚本.sh-link") != string::npos);
    ex("readEdit", name + "-link", "", open("empty", O_WRONLY), false);
    ex("unlink", name + "-link");
    assert(access(name.c_str(), F_OK) == 0);
    ex("rmdir", path, "", -1, false);
    ex("unlink", name + "3");
    ex("unlink", name);
    ex("unlink", file);
    ex("rmdir", path);
    assert(c.shell("printf ok"));
    string commandResult;
    for (int i = 0; i < 500 && commandResult.empty(); ++i) {
        usleep(10000);
        commandResult = c.shellPoll();
    }
    assert(commandResult.find("\"ok\":true") != string::npos);
    assert(commandResult.find("\"output\":\"ok\"") != string::npos);
    assert(c.shell("printf again"));
    commandResult.clear();
    for (int i = 0; i < 500 && commandResult.empty(); ++i) {
        usleep(10000);
        commandResult = c.shellPoll();
    }
    assert(commandResult.find("\"ok\":true") != string::npos);
    if (!only) {
        auto input = make_unique<Buffer>();
        input->bytes = {'x', 0};
        assert(c.enqueue(move(input)));
        event("data");
    }
    c.cancel();
    cout << (only ? "SFTP only" : "PTY") << " ok" << endl;
}
