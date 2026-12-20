// External process counters for an uninstrumented macOS release build.
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <time.h>
#include <errno.h>
#include <inttypes.h>

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr,"usage: meter pid seconds\n"); return 2; }
    int pid = atoi(argv[1]), seconds = atoi(argv[2]);
    if (pid < 1 || seconds < 0) return 2;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    const double secondsPerTick = 1e-9 * timebase.numer / timebase.denom;
    uint64_t start = mach_absolute_time(), birth = 0;
    puts("wall_s,cpu_ms,footprint_bytes,rss_bytes,instructions,cycles,interrupts,idle_wakeups,energy_nj,logical_writes,disk_writes");
    for (int i=0; i<=seconds; ++i) {
        if (i > 0) mach_wait_until(start + (uint64_t)(i / secondsPerTick));
        struct rusage_info_v6 r = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r)) { perror("proc_pid_rusage"); return 1; }
        if (i && birth != r.ri_proc_start_abstime) return 1;
        birth = r.ri_proc_start_abstime;
        printf("%.6f,%.6f,%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
               (mach_absolute_time()-start)*secondsPerTick,
               (r.ri_user_time+r.ri_system_time)*secondsPerTick*1e3,
               r.ri_phys_footprint,r.ri_resident_size,r.ri_instructions,r.ri_cycles,
               r.ri_interrupt_wkups,r.ri_pkg_idle_wkups,r.ri_energy_nj,r.ri_logical_writes,r.ri_diskio_byteswritten);
        fflush(stdout);
    }
}
