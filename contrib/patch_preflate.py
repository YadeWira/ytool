#!/usr/bin/env python3
"""ytool's patches to deus-libri/preflate (contrib/.csrc/preflate), shared by
build-plugins-{linux,windows,windows-x86}.sh. Idempotent: each checks its marker.

1. TaskPool::addTask checked `_state == INIT` with no lock: two threads in their
   first preflate call could both start the pool. std::call_once instead.
2. TaskPool::shutdown(): stop and join the workers, called by ytool (the
   wrapper's shutdown_pool) before it unloads the library. 0.9.9j gave preflate
   1 MB meta blocks, so the pool now starts; on Windows the destructor ran in
   DLL_PROCESS_DETACH, under the loader lock, and joined workers that needed
   that lock to exit: ytool hung after writing the .ytp. The destructor no
   longer joins on Windows (it detaches whatever shutdown did not stop).
"""
import sys, os

d = sys.argv[1]
h = os.path.join(d, "support", "task_pool.h")
c = os.path.join(d, "support", "task_pool.cpp")
H = open(h).read()
C = open(c).read()

if "_onceInit" not in H:
    H = H.replace("""    if (_state == INIT) {
      _init();
    }""", """    std::call_once(_onceInit, [this] { _init(); });""")
    H = H.replace("std::queue<std::function<void()>> _tasks;",
                  "std::queue<std::function<void()>> _tasks;\n  std::once_flag _onceInit;")
    assert "_onceInit" in H, "task_pool.h: call_once patch did not apply"

if "void shutdown();" not in H:
    H = H.replace("  ~TaskPool();\n", "  ~TaskPool();\n  void shutdown();   // ytool: join the workers before the library is unloaded\n", 1)
    assert "void shutdown();" in H

if "TaskPool::shutdown()" not in C:
    old = """TaskPool::~TaskPool() {
  _state = FINISH;
  _condition.notify_all();
  for (auto& thr : _workers) {
    if (thr.joinable()) {
      thr.join();
    }
  }
}"""
    new = """void TaskPool::shutdown() {   // ytool
  {
    std::unique_lock<std::mutex> lock(_mutex);
    _state = FINISH;
  }
  _condition.notify_all();
  for (auto& thr : _workers) {
    if (thr.joinable()) {
      thr.join();
    }
  }
}

TaskPool::~TaskPool() {
#ifdef _WIN32
  // ytool: here we may be in DLL_PROCESS_DETACH, under the loader lock, which a
  // worker needs to exit: joining hung. shutdown() joins them beforehand.
  for (auto& thr : _workers) {
    if (thr.joinable()) {
      thr.detach();
    }
  }
#else
  shutdown();
#endif
}"""
    assert old in C, "task_pool.cpp: destructor not found"
    C = C.replace(old, new, 1)

open(h, "w").write(H)
open(c, "w").write(C)
print("   preflate patched (call_once, shutdown)")
