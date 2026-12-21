#pragma once

#include <cstdio>

namespace Hdc {
// The N-API worker runs the client libuv loop on its own thread. Only explicit
// client writes use this scope. Server threads and normal stdio are unaffected.
class CommandOutput final {
public:
    static FILE *Out() { return current_ ? current_->out_ : stdout; }
    static FILE *Err() { return current_ ? current_->err_ : stderr; }

    CommandOutput(const char *outPath, const char *errPath)
        : out_(fopen(outPath, "we")), err_(fopen(errPath, "we")), previous_(current_)
    {
        if (Ready()) {
            current_ = this;
        }
    }

    CommandOutput(const CommandOutput &) = delete;
    CommandOutput &operator=(const CommandOutput &) = delete;
    ~CommandOutput() { Finish(); }

    bool Ready() const { return out_ && err_; }

    bool Finish()
    {
        if (current_ == this) {
            current_ = previous_;
        }
        const bool outOk = Close(out_);
        const bool errOk = Close(err_);
        return outOk && errOk;
    }

private:
    static bool Close(FILE *&stream)
    {
        if (!stream) return false;
        const bool ok = !ferror(stream);
        const int result = fclose(stream);
        stream = nullptr;
        return ok && result == 0;
    }

    inline static thread_local CommandOutput *current_ = nullptr;
    FILE *out_;
    FILE *err_;
    CommandOutput *previous_;
};
} // namespace Hdc
