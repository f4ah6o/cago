#pragma once

#include <utility>

namespace cago {
template <class F> class ScopeExit {
public:
  explicit ScopeExit(F fn) : fn_(std::move(fn)) {}
  ScopeExit(const ScopeExit &) = delete;
  ScopeExit &operator=(const ScopeExit &) = delete;
  ~ScopeExit() noexcept {
    if (active_) {
      fn_();
    }
  }
  void release() noexcept { active_ = false; }

private:
  F fn_;
  bool active_ = true;
};
} // namespace cago
