/* Log ring consumer: launcher main thread only (uses newlib and fsdev). */

#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "o2n/boot.h"
#include "o2n/config.h"
#include "o2n/log.h"

static FILE *g_file;
static void (*g_mirror)(const char *line, size_t len);
static uint64_t g_dropped_seen;

static void sink(void *ctx, const char *line, size_t len)
{
    (void)ctx;
    if (g_file) {
        fwrite(line, 1, len, g_file);
        fputc('\n', g_file);
    }
    if (g_mirror) {
        g_mirror(line, len);
    }
}

bool o2n_logfile_open(const char *path)
{
    o2n_logfile_close();
    char prev[O2N_PATH_MAX];
    snprintf(prev, sizeof(prev), "%s/prev.log", O2N_LOG_DIR);
    remove(prev);
    rename(path, prev);
    /* The diagnostic dumps of an earlier run (nvn_dk.c), so a pull holds
       only this run's. */
    for (int i = 1; i <= 16; i++) {
        char old[O2N_PATH_MAX];
        snprintf(old, sizeof(old), "%s/screen-%d.bmp", O2N_LOG_DIR, i);
        remove(old);
        snprintf(old, sizeof(old), "%s/rb-%d.bin", O2N_LOG_DIR, i);
        remove(old);
    }
    g_file = fopen(path, "w");
    return g_file != NULL;
}

void o2n_logfile_pump(void)
{
    uint64_t dropped = o2n_log_dropped();
    if (dropped != g_dropped_seen) {
        char line[96];
        int n = snprintf(line, sizeof(line), "E log ring overflow: %llu lines dropped so far",
                         (unsigned long long)dropped);
        sink(NULL, line, (size_t)n);
        g_dropped_seen = dropped;
    }
    size_t lines = o2n_log_drain(sink, NULL);
    if (g_file && lines) {
        fflush(g_file);
        fsync(fileno(g_file));
    }
}

void o2n_logfile_close(void)
{
    if (g_file) {
        o2n_logfile_pump();
        fclose(g_file);
        g_file = NULL;
    }
}

void o2n_logfile_set_mirror(void (*print)(const char *line, size_t len))
{
    g_mirror = print;
}

void o2n_summary_write(const char *text)
{
    char path[O2N_PATH_MAX];
    snprintf(path, sizeof(path), "%s/last-summary.txt", O2N_LOG_DIR);
    FILE *f = fopen(path, "w");
    if (!f) {
        return;
    }
    fputs(text, f);
    fputc('\n', f);
    fflush(f);
    fsync(fileno(f));
    fclose(f);
}

bool o2n_summary_read(char *out, size_t outsz)
{
    char path[O2N_PATH_MAX];
    snprintf(path, sizeof(path), "%s/last-summary.txt", O2N_LOG_DIR);
    FILE *f = fopen(path, "r");
    if (!f) {
        return false;
    }
    size_t n = fread(out, 1, outsz - 1, f);
    out[n] = 0;
    fclose(f);
    return n > 0;
}
