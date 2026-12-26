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
3. No memory (0.9.9am): an exception between addTask and get() left workers
   using variables of a function that had returned; and one thread that could
   not be made threw away those that could. The wrapper turns what is left,
   std::bad_alloc, into "false" (it ended ytool: exit code 134).
"""
import sys, os

d = sys.argv[1]
h = os.path.join(d, "support", "task_pool.h")
c = os.path.join(d, "support", "task_pool.cpp")
H = open(h).read()
C = open(c).read()

if "_onceInit" not in H and "_initMutex" not in H:
    H = H.replace("""    if (_state == INIT) {
      _init();
    }""", """    std::call_once(_onceInit, [this] { _init(); });""")
    H = H.replace("std::queue<std::function<void()>> _tasks;",
                  "std::queue<std::function<void()>> _tasks;\n  std::once_flag _onceInit;")
    assert "_onceInit" in H, "task_pool.h: call_once patch did not apply"
# 0.9.9am: mingw's call_once hangs for ever once its function has thrown (no
# memory for the first thread); a mutex, and the next call tries again
if "_initMutex" not in H:
    H = H.replace("    std::call_once(_onceInit, [this] { _init(); });", """    {
      std::lock_guard<std::mutex> init(_initMutex);
      if (_workers.empty()) {
        _init();
      }
    }""")
    H = H.replace("std::once_flag _onceInit;", "std::mutex _initMutex;")
    assert "_onceInit" not in H and H.count("_initMutex") == 2, "task_pool.h: mutex patch did not apply"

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

if "ytool: those there are" not in C:
    old = "    _workers.emplace_back(workerLoop);\n"
    assert old in C, "task_pool.cpp: _init not found"
    C = C.replace(old, """    try {
      _workers.emplace_back(workerLoop);
    } catch (...) {   // ytool: those there are will do
      if (_workers.empty()) {
        throw;
      }
      break;
    }
""", 1)

for f, T in (("preflate_decoder.cpp", "PreflateDecoderTask"),
             ("preflate_reencoder.cpp", "PreflateReencoderTask")):
    p = os.path.join(d, f)
    S = open(p).read()
    if "YtoolDrain" not in S:
        old = "  bool fail = false;\n"
        assert S.count(old) == 1 and S.index("futureQueue;") < S.index(old), f
        S = S.replace(old, old + """  // ytool: on every way out, no worker may still be using what is declared here
  struct YtoolDrain {
    std::queue<std::future<std::shared_ptr<%s>>>& q;
    bool& fail;
    ~YtoolDrain() {
      if (!q.empty()) {
        fail = true;
      }
      for (; !q.empty(); q.pop()) {
        if (q.front().valid()) {
          q.front().wait();
        }
      }
    }
  } ytoolDrain{futureQueue, fail};
""" % T, 1)
        # the place in the queue first: with no memory for it, the task was
        # already running and nobody waited for it
        i = S.index("futureQueue.push(globalTaskPool.addTask(")
        j = S.index("      }));\n", i)
        S = (S[:i] + "futureQueue.emplace();\n      futureQueue.back() = globalTaskPool.addTask(" +
             S[i + len("futureQueue.push(globalTaskPool.addTask("):j] + "      });\n" +
             S[j + len("      }));\n"):])
        assert "futureQueue.push(" not in S, f
        open(p, "w").write(S)

open(h, "w").write(H)
open(c, "w").write(C)
print("   preflate patched (call_once, shutdown, no memory)")
