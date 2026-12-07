// SPDX-License-Identifier: (LGPL-2.1 OR BSD-2-Clause)
#include <argp.h>
#include <signal.h>
#include <stdio.h>
#include <unistd.h>
#include <time.h>
#include <bpf/libbpf.h>
#include <bpf/bpf.h>
#include "demo.h"
#include "demo.skel.h"
#include "trace_helpers.h"

static struct env {
	int pid;
	bool verbose;
} env = {
	.pid = -1,
};

static volatile bool exiting;

const char *argp_program_version = "demo 0.1";
const char *argp_program_bug_address =
	"https://github.com/iovisor/bcc/tree/master/libbpf-tools";
const char argp_program_doc[] =
"Show sched_switch events (pid + comm) via ringbuf.\n"
"\n"
"USAGE: demo [--help] [-p PID]\n"
"\n"
"EXAMPLES:\n"
"    demo                 # trace all sched_switch events\n"
"    demo -p 1234         # only trace pid 1234";

static const struct argp_option opts[] = {
	{ "pid", 'p', "PID", 0, "Trace this PID only" },
	{ "verbose", 'v', NULL, 0, "Verbose debug output" },
	{ NULL, 'h', NULL, OPTION_HIDDEN, "Show the full help" },
	{},
};

static error_t parse_arg(int key, char *arg, struct argp_state *state)
{
	switch (key) {
	case 'h':
		argp_state_help(state, stderr, ARGP_HELP_STD_HELP);
		break;
	case 'v':
		env.verbose = true;
		break;
	case 'p':
		errno = 0;
		env.pid = strtol(arg, NULL, 10);
		if (errno || env.pid < 0) {
			fprintf(stderr, "invalid PID: %s\n", arg);
			argp_usage(state);
		}
		break;
	default:
		return ARGP_ERR_UNKNOWN;
	}
	return 0;
}

static int libbpf_print_fn(enum libbpf_print_level level, const char *format, va_list args)
{
	if (level == LIBBPF_DEBUG && !env.verbose)
		return 0;
	return vfprintf(stderr, format, args);
}

static int handle_event(void *ctx, void *data, size_t data_sz)
{
	const struct event *e = data;

	printf("%-8u %-16s\n", e->pid, e->comm);
	return 0;
}

static void sig_int(int signo)
{
	exiting = true;
}

int main(int argc, char **argv)
{
	static const struct argp argp = {
		.options = opts,
		.parser = parse_arg,
		.doc = argp_program_doc,
	};
	struct ring_buffer *rb = NULL;
	struct demo_bpf *obj;
	int err;

	err = argp_parse(&argp, argc, argv, 0, NULL, NULL);
	if (err)
		return err;

	libbpf_set_print(libbpf_print_fn);

	obj = demo_bpf__open();
	if (!obj) {
		fprintf(stderr, "failed to open demo BPF object\n");
		return 1;
	}

	/* initialize global data (filter PID) before load */
	obj->rodata->targ_pid = env.pid;

	err = demo_bpf__load(obj);
	if (err) {
		fprintf(stderr, "failed to load demo BPF object: %d\n", err);
		goto cleanup;
	}

	err = demo_bpf__attach(obj);
	if (err) {
		fprintf(stderr, "failed to attach demo BPF object: %d\n", err);
		goto cleanup;
	}

	rb = ring_buffer__new(bpf_map__fd(obj->maps.events),
			      handle_event, NULL, NULL);
	if (!rb) {
		err = -1;
		fprintf(stderr, "failed to create ring buffer\n");
		goto cleanup;
	}

	if (signal(SIGINT, sig_int) == SIG_ERR) {
		fprintf(stderr, "can't set signal handler: %d\n", errno);
		err = 1;
		goto cleanup;
	}

	printf("%-8s %-16s\n", "PID", "COMM");

	/* process events */
	while (!exiting) {
		err = ring_buffer__poll(rb, 100 /* timeout, ms */);
		if (err == -EINTR) {
			err = 0;
			break;
		}
		if (err < 0) {
			fprintf(stderr, "ring buffer poll failed: %d\n", err);
			break;
		}
	}

cleanup:
	ring_buffer__free(rb);
	demo_bpf__destroy(obj);
	return err != 0;
}
