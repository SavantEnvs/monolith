// libFuzzer harnesses + file-input wrapper for Tools/MonolithQuery/monolith_query.cpp.
// The tool is a CLI; every harness drives its real `main` (renamed with -Dmain) with an argv, against
// a small seeded SQLite DB copied to a scratch dir at start-up (the tool opens its DB read/write, so the
// committed seed is never touched). One source file, mode picked by -DMQ_MODE_*:
//   MQ_MODE_HEADER  input = a C++ header; `source lint_header <file>` and `source read_file <file>`
//   MQ_MODE_CURSOR  input = a pagination cursor; `cppreflect list_uproperties --cursor=<input>`
//   MQ_MODE_QUERY   input = [selector byte][query text]; search/lookup actions of source/project/RI
//   MQ_MODE_DB_SOURCE / MQ_MODE_DB_PROJECT / MQ_MODE_DB_RI
//                   input = a SQLite file used as the tool's DB; runs `source search_source AActor`,
//                   `project search Hero` or `cppreflect list_uproperties AMyActor` against it.
//                   The tool die()s -> std::exit(1) on a bad DB (a normal "error" result, not a bug), so
//                   in these modes exit() is turned into a C++ exception the harness catches: destructors
//                   still run (the sqlite handle is closed) and the fuzzer keeps iterating.
#if defined(MQ_MODE_DB_SOURCE) || defined(MQ_MODE_DB_PROJECT) || defined(MQ_MODE_DB_RI)
#define MQ_MODE_DB 1
#include <cstdlib>
#include <cstdio>
#include <iostream>
struct MqExit { int code; };
namespace std { [[noreturn]] inline void mq_exit(int c) { throw MqExit{c}; } }
[[noreturn]] inline void mq_exit(int c) { throw MqExit{c}; }
#endif
// Pull in every header the tool uses BEFORE the exit macro, so only the tool's own calls are rewritten.
#include <cstring>
#include <string>
#include <vector>
#include <map>
#include <set>
#include <fstream>
#include <sstream>
#include <algorithm>
#include <functional>
#include <filesystem>
#include <ctime>
#include <cstdint>
#include <regex>
#include <cctype>
#include "sqlite3.h"
#include <nlohmann/json.hpp>
#ifdef MQ_MODE_DB
#define exit(c) mq_exit(c)
#endif
#define main monolith_query_main
#include "../Tools/MonolithQuery/monolith_query.cpp"
#undef main
#ifdef MQ_MODE_DB
#undef exit
#endif

#include <libgen.h>
#include <unistd.h>

static std::string g_dir;      // scratch dir
static std::string g_src_db;   // scratch copy of the seeded EngineSource.db
static std::string g_proj_db;  // scratch copy of the seeded ProjectIndex.db

static std::string exe_dir() {
    char buf[4096];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0) return ".";
    buf[n] = 0;
    return dirname(buf);
}

static void copy_file(const std::string& from, const std::string& to) {
    std::ifstream in(from, std::ios::binary);
    std::ofstream out(to, std::ios::binary);
    out << in.rdbuf();
}

static void setup_scratch(bool copy_seeds) {
    const char* t = getenv("TMPDIR");
    std::string tmpl = std::string(t && *t ? t : "/tmp") + "/mq-XXXXXX";
    std::vector<char> b(tmpl.begin(), tmpl.end());
    b.push_back(0);
    if (!mkdtemp(b.data())) _exit(3);
    g_dir = b.data();
    g_src_db = g_dir + "/EngineSource.db";
    g_proj_db = g_dir + "/ProjectIndex.db";
    if (copy_seeds) {
        std::string seed = exe_dir() + "/mayhem/seed";
        copy_file(seed + "/EngineSource.db", g_src_db);
        copy_file(seed + "/ProjectIndex.db", g_proj_db);
    }
}

static int run_tool(const std::vector<std::string>& a) {
    std::vector<std::string> s = a;
    std::vector<char*> argv;
    for (auto& x : s) argv.push_back(const_cast<char*>(x.c_str()));
    argv.push_back(nullptr);
    return monolith_query_main((int)s.size(), argv.data());
}

struct NullBuf : std::streambuf {
    int overflow(int c) override { return c; }
    std::streamsize xsputn(const char*, std::streamsize n) override { return n; }
};

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    setup_scratch(true);
    // The tool prints its results through std::cout; drop them (still formatted, just not written).
    static NullBuf nb;
    std::cout.rdbuf(&nb);
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
#if defined(MQ_MODE_HEADER)
    std::string path = g_dir + "/Source/Mod/Public/Input.h";
    fs::create_directories(g_dir + "/Source/Mod/Public");
    { std::ofstream f(path, std::ios::binary); f.write((const char*)data, size); }
    run_tool({"monolith_query", "source", "lint_header", path, "--source_db=" + g_src_db});
    run_tool({"monolith_query", "source", "read_file", path, "1", "50", "--source_db=" + g_src_db});
#elif defined(MQ_MODE_CURSOR)
    std::string cur((const char*)data, size);
    run_tool({"monolith_query", "cppreflect", "list_uproperties", "AMyActor", "--source_db=" + g_src_db,
              "--cursor=" + cur});
#elif defined(MQ_MODE_QUERY)
    if (size < 1) return -1;
    // Only actions that report "not found" as a result: the others (read_source, find_references,
    // get_class_hierarchy, ...) die() -> exit(1) on an unknown symbol, which libFuzzer reports as a crash.
    static const char* const kActs[][2] = {
        {"source", "search_source"}, {"source", "verify_symbols"}, {"source", "check_deprecations"},
        {"source", "find_example_usage"}, {"project", "search"}, {"project", "find_by_type"},
        {"project", "get_asset_details"}, {"cppreflect", "get_uclass"}, {"cppreflect", "find_class_specifier"},
        {"decision", "list_decisions"}, {"risk", "get_hotspot_score"},
    };
    const size_t n = sizeof(kActs) / sizeof(kActs[0]);
    const auto& act = kActs[data[0] % n];
    std::string q((const char*)data + 1, size - 1);
    run_tool({"monolith_query", act[0], act[1], q, "--source_db=" + g_src_db, "--project_db=" + g_proj_db});
#elif defined(MQ_MODE_DB)
    // The fuzzed bytes become the DB the namespace reads (fresh file every iteration, no stale journal).
    std::string db = g_dir + "/Fuzz.db";
    for (const char* suf : {"", "-journal", "-wal", "-shm"}) unlink((db + suf).c_str());
    { std::ofstream f(db, std::ios::binary); f.write((const char*)data, size); }
#if defined(MQ_MODE_DB_PROJECT)
    std::vector<std::string> a = {"monolith_query", "project", "search", "Hero", "--project_db=" + db,
                                  "--source_db=" + g_src_db};
#elif defined(MQ_MODE_DB_RI)
    std::vector<std::string> a = {"monolith_query", "cppreflect", "list_uproperties", "AMyActor",
                                  "--source_db=" + db, "--project_db=" + g_proj_db};
#else
    std::vector<std::string> a = {"monolith_query", "source", "search_source", "AActor", "--source_db=" + db,
                                  "--project_db=" + g_proj_db};
#endif
    try { run_tool(a); } catch (const MqExit&) { /* the tool's own error exit: a valid outcome */ }
#endif
    return 0;
}
