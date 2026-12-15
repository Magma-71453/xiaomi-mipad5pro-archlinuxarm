/* test_keep — a keep rule is a matched exemption: no affinity/cpuset/nice writes. */
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "sp_apply.h"
#include "sp_conf.h"
#include "sp_fixture.h"
#include "sp_log.h"
#include "sp_test.h"

#define COMPILE_RE "^(make|gmake|ninja|cc1|cc1plus|lto1|ld|ld[.]lld|clang|clang[+][+])$"

static int write_config(const char *path, const char *sysfs, const char *cgroup) {
    FILE *file = fopen(path, "w");
    if (!file) return -1;
    fprintf(file,
            "[global]\n"
            "cpuset_root = %s\n"
            "enable_cgroup = true\n"
            "restore_on_exit = false\n"
            "log_level = error\n"
            "[topology]\n"
            "sysfs_root = %s\n"
            "\n"
            "[rule compile-keep]\n"
            "profile = background\n"
            "cluster = keep\n"
            "process = %s\n"
            "reason = compile processes stay untouched\n"
            "\n"
            "[rule background-pkg]\n"
            "profile = background\n"
            "cluster = auto\n"
            "process = ^(pacman|packagekitd?|libalpm|flatpak)$\n"
            "cpuset = background\n"
            "reason = package management runs on little cores\n",
            cgroup, sysfs, COMPILE_RE);
    fclose(file);
    return 0;
}

static void test_compile_keep_no_writes(void) {
    char tmp[512];
    CHECK(sp_fixture_mkdtemp(tmp, sizeof tmp) != NULL);
    char sysfs[1024], cgroup[1024], config[1024];
    CHECK(sp_path_join(sysfs, sizeof sysfs, tmp, "sys") == 0);
    CHECK(sp_path_join(cgroup, sizeof cgroup, tmp, "cgroup") == 0);
    CHECK(sp_path_join(config, sizeof config, tmp, "schedplace.conf") == 0);
    const int caps[8] = {284, 284, 284, 284, 871, 871, 871, 1024};
    CHECK(sp_fixture_sysfs(sysfs, caps, NULL, 8, "0-7") == 0);
    CHECK(sp_mkdir_p(cgroup, 0755) == 0);
    /* sentinel values that any cpuset/threads write would overwrite */
    CHECK(sp_fixture_write(tmp, "cgroup/background/cpuset.cpus", "7") == 0);
    CHECK(sp_fixture_write(tmp, "cgroup/background/cpuset.mems", "0") == 0);
    CHECK(sp_fixture_write(tmp, "cgroup/background/cgroup.threads", "999999") == 0);
    CHECK(write_config(config, sysfs, cgroup) == 0);

    struct sp_config cfg;
    char err[256];
    err[0] = '\0';
    CHECK_MSG(sp_conf_load(&cfg, config, err, sizeof err) == 0, "load failed: %s", err);
    CHECK(sp_conf_validate(&cfg, false, err, sizeof err) == 0);
    CHECK(cfg.rules.count == 2);
    CHECK(sp_streq(cfg.rules.rules[0].name, "compile-keep"));
    CHECK(cfg.rules.rules[0].cluster == SP_CLUSTER_KEEP);
    CHECK(sp_streq(cfg.rules.rules[1].name, "background-pkg"));

    struct sp_topology topo;
    CHECK(sp_topo_discover(&topo, sysfs, err, sizeof err) == 0);
    cpu_set_t original;
    CHECK(sched_getaffinity(0, sizeof original, &original) == 0);

    static const char *const names[] = {"make", "gmake", "ninja", "cc1", "cc1plus",
                                        "lto1", "ld", "ld.lld", "clang", "clang++"};
    struct sp_stats stats;
    memset(&stats, 0, sizeof stats);
    unsigned long long scan_id = 0;
    for (size_t i = 0; i < sizeof names / sizeof names[0]; ++i) {
        const char *name = names[i];
        struct sp_match_input input;
        memset(&input, 0, sizeof input);
        input.pcomm = name;
        input.tcomm = name;
        input.exe = "/usr/bin/build-tool";
        input.cgroup = "/user.slice/user-1000.slice/session.scope";
        input.has_uid = true;
        input.uid = 1000;
        CHECK_MSG(sp_rules_match(&cfg.rules, &input) == 0, "%s did not hit compile-keep",
                  name);

        struct sp_proc_info proc;
        memset(&proc, 0, sizeof proc);
        proc.pid = getpid();
        proc.uid = getuid();
        sp_strlcpy(proc.comm, name, sizeof proc.comm);
        sp_strlcpy(proc.exe, input.exe, sizeof proc.exe);
        sp_strlcpy(proc.cgroup, input.cgroup, sizeof proc.cgroup);

        struct sp_thread_info thread;
        memset(&thread, 0, sizeof thread);
        thread.pid = getpid();
        thread.tid = getpid();
        thread.proc = &proc;
        sp_strlcpy(thread.comm, name, sizeof thread.comm);
        thread.affinity = original;
        thread.affinity_valid = true;

        struct sp_decision decision;
        err[0] = '\0';
        CHECK_MSG(sp_apply_thread(&cfg, &topo, &thread, 0, ++scan_id, &stats, &decision, err,
                                  sizeof err) == 0,
                  "%s apply failed: %s", name, err);
        CHECK_MSG(decision.result == SP_RESULT_KEEP, "%s result=%s", name,
                  sp_result_name(decision.result));
        CHECK(!decision.has_mask);
    }
    CHECK(stats.decisions == sizeof names / sizeof names[0]);
    CHECK(stats.affinity_applied == 0);
    CHECK(stats.cgroup_applied == 0);
    CHECK(stats.nice_applied == 0);
    CHECK(stats.refused_writes == 0);

    cpu_set_t after;
    CHECK(sched_getaffinity(0, sizeof after, &after) == 0);
    CHECK(sp_cpuset_equal(&after, &original));
    char text[SP_TEXT_MAX];
    CHECK(sp_fixture_read(tmp, "cgroup/background/cpuset.cpus", text, sizeof text) >= 0);
    CHECK_STR(text, "7");
    CHECK(sp_fixture_read(tmp, "cgroup/background/cpuset.mems", text, sizeof text) >= 0);
    CHECK_STR(text, "0");
    CHECK(sp_fixture_read(tmp, "cgroup/background/cgroup.threads", text, sizeof text) >= 0);
    CHECK_STR(text, "999999");

    /* keep is scoped to the compile set: build drivers no longer hit background-pkg */
    struct sp_match_input pkg;
    memset(&pkg, 0, sizeof pkg);
    pkg.cgroup = "/user.slice/user-1000.slice/session.scope";
    pkg.has_uid = true;
    pkg.uid = 1000;
    static const char *const drivers[] = {"makepkg", "paru", "yay", "pamac-manager"};
    for (size_t i = 0; i < sizeof drivers / sizeof drivers[0]; ++i) {
        pkg.pcomm = drivers[i];
        pkg.tcomm = drivers[i];
        CHECK_MSG(sp_rules_match(&cfg.rules, &pkg) == -1, "%s unexpectedly matched",
                  drivers[i]);
    }
    pkg.pcomm = "pacman";
    pkg.tcomm = "pacman";
    CHECK(sp_rules_match(&cfg.rules, &pkg) == 1);

    pkg.pcomm = "bash";
    pkg.tcomm = "bash";
    CHECK(sp_rules_match(&cfg.rules, &pkg) == -1);

    sp_ruleset_free(&cfg.rules);
    sp_apply_reset_for_tests();
    sp_fixture_remove(tmp);
}

static void test_keep_restores_restricted_affinity(void) {
    char tmp[512];
    CHECK(sp_fixture_mkdtemp(tmp, sizeof tmp) != NULL);
    char sysfs[1024], cgroup[1024], config[1024];
    CHECK(sp_path_join(sysfs, sizeof sysfs, tmp, "sys") == 0);
    CHECK(sp_path_join(cgroup, sizeof cgroup, tmp, "cgroup") == 0);
    CHECK(sp_path_join(config, sizeof config, tmp, "schedplace.conf") == 0);
    const int caps[8] = {284, 284, 284, 284, 871, 871, 871, 1024};
    CHECK(sp_fixture_sysfs(sysfs, caps, NULL, 8, "0-7") == 0);
    CHECK(sp_mkdir_p(cgroup, 0755) == 0);
    CHECK(sp_fixture_write(tmp, "cgroup/background/cpuset.cpus", "7") == 0);
    CHECK(sp_fixture_write(tmp, "cgroup/background/cpuset.mems", "0") == 0);
    CHECK(sp_fixture_write(tmp, "cgroup/background/cgroup.threads", "999999") == 0);
    CHECK(write_config(config, sysfs, cgroup) == 0);

    struct sp_config cfg;
    char err[256];
    err[0] = '\0';
    CHECK_MSG(sp_conf_load(&cfg, config, err, sizeof err) == 0, "load failed: %s", err);
    CHECK(sp_conf_validate(&cfg, false, err, sizeof err) == 0);
    struct sp_topology topo;
    CHECK(sp_topo_discover(&topo, sysfs, err, sizeof err) == 0);

    cpu_set_t original;
    CHECK(sched_getaffinity(0, sizeof original, &original) == 0);
    cpu_set_t limited;
    CPU_ZERO(&limited);
    CPU_SET(0, &limited);
    CHECK(sched_setaffinity(0, sizeof limited, &limited) == 0);
    cpu_set_t current;
    CHECK(sched_getaffinity(0, sizeof current, &current) == 0);
    CHECK(sp_cpuset_equal(&current, &limited));

    struct sp_proc_info proc;
    memset(&proc, 0, sizeof proc);
    proc.pid = getpid();
    proc.uid = getuid();
    sp_strlcpy(proc.comm, "make", sizeof proc.comm);
    sp_strlcpy(proc.exe, "/usr/bin/make", sizeof proc.exe);
    sp_strlcpy(proc.cgroup, "/user.slice/user-1000.slice/session.scope", sizeof proc.cgroup);

    struct sp_thread_info thread;
    memset(&thread, 0, sizeof thread);
    thread.pid = getpid();
    thread.tid = getpid();
    thread.proc = &proc;
    sp_strlcpy(thread.comm, "make", sizeof thread.comm);
    thread.affinity = current;
    thread.affinity_valid = true;

    struct sp_stats stats;
    memset(&stats, 0, sizeof stats);
    struct sp_decision decision;

    cfg.dry_run = true;
    CHECK(sp_apply_thread(&cfg, &topo, &thread, 0, 1, &stats, &decision, err, sizeof err) == 0);
    CHECK(decision.result == SP_RESULT_DRY_RUN);
    CHECK(decision.has_mask);
    CHECK(sp_cpuset_equal(&decision.mask, &topo.online));
    CHECK(stats.affinity_applied == 0);
    CHECK(sched_getaffinity(0, sizeof current, &current) == 0);
    CHECK(sp_cpuset_equal(&current, &limited));

    cfg.dry_run = false;
    CHECK(sp_apply_thread(&cfg, &topo, &thread, 0, 2, &stats, &decision, err, sizeof err) == 0);
    CHECK(decision.result == SP_RESULT_APPLIED);
    CHECK(decision.has_mask);
    CHECK(sp_cpuset_equal(&decision.mask, &topo.online));
    CHECK(stats.affinity_applied == 1);
    CHECK(stats.cgroup_applied == 0);
    CHECK(stats.nice_applied == 0);
    CHECK(sched_getaffinity(0, sizeof current, &current) == 0);
    CHECK(sp_cpuset_equal(&current, &topo.online));

    /* always give the test process its original mask back */
    CHECK(sched_setaffinity(0, sizeof original, &original) == 0);
    CHECK(sched_getaffinity(0, sizeof current, &current) == 0);
    CHECK(sp_cpuset_equal(&current, &original));

    char text[SP_TEXT_MAX];
    CHECK(sp_fixture_read(tmp, "cgroup/background/cpuset.cpus", text, sizeof text) >= 0);
    CHECK_STR(text, "7");
    CHECK(sp_fixture_read(tmp, "cgroup/background/cgroup.threads", text, sizeof text) >= 0);
    CHECK_STR(text, "999999");

    sp_ruleset_free(&cfg.rules);
    sp_apply_reset_for_tests();
    sp_fixture_remove(tmp);
}

int main(void) {
    sp_log_init("test_keep", SP_LOG_ERROR);
    test_compile_keep_no_writes();
    test_keep_restores_restricted_affinity();
    return sp_test_report("test_keep");
}
