/*
 * P2-z: N SRT callers in one process, each receiving the same live stream and discarding it, the
 * load side of a fan-out measurement. Callers connect one every RAMP_MS; each is non-blocking and
 * read through one epoll set. The passphrase, if any, is read from SRT_PASSPHRASE and never printed.
 *
 *   srt-sink-many -c HOST:PORT -n N [-l LATENCY_MS] [-r RAMP_MS] [-t SECONDS] [-s STATS_S]
 *
 * Every STATS_S seconds (default 5) a line on stderr: epoch time, callers connected, broken and
 * still connecting, the interval's received payload rate across all, the slowest caller's rate,
 * and the interval's packets lost and dropped (too late to play) summed over callers. At the end,
 * one JSON line on stdout with the totals.
 *
 *   cc -O2 -o srt-sink-many srt-sink-many.c $(pkg-config --cflags --libs srt)
 */
#include <arpa/inet.h>
#include <netdb.h>
#include <signal.h>
#include <srt/srt.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#define MAXN 4096
#define HSZ 16384

static SRTSOCKET hkey[HSZ];
static int hval[HSZ];

static void hput(SRTSOCKET k, int v)
{
	unsigned h = (unsigned)k * 2654435761u % HSZ;
	while (hkey[h])
		h = (h + 1) % HSZ;
	hkey[h] = k;
	hval[h] = v;
}

static int hget(SRTSOCKET k)
{
	unsigned h = (unsigned)k * 2654435761u % HSZ;
	while (hkey[h] && hkey[h] != k)
		h = (h + 1) % HSZ;
	return hkey[h] ? hval[h] : -1;
}

static volatile sig_atomic_t stop;
static void on_sig(int s) { (void)s; stop = 1; }

static double now(void)
{
	struct timeval tv;
	gettimeofday(&tv, NULL);
	return tv.tv_sec + tv.tv_usec / 1e6;
}

struct caller {
	SRTSOCKET s;
	unsigned long long bytes, bytes_iv;
	int state; /* 0 connecting, 1 connected, 2 broken */
};

int main(int argc, char **argv)
{
	const char *dst = NULL;
	int n = 0, latency = 120, ramp_ms = 150, secs = 0, stats_s = 5, opt;
	while ((opt = getopt(argc, argv, "c:n:l:r:t:s:")) != -1) {
		switch (opt) {
		case 'c': dst = optarg; break;
		case 'n': n = atoi(optarg); break;
		case 'l': latency = atoi(optarg); break;
		case 'r': ramp_ms = atoi(optarg); break;
		case 't': secs = atoi(optarg); break;
		case 's': stats_s = atoi(optarg); break;
		default:
			fprintf(stderr, "usage: srt-sink-many -c HOST:PORT -n N [-l LATENCY_MS] [-r RAMP_MS] [-t SECONDS] [-s STATS_S]\n");
			return 2;
		}
	}
	const char *colon = dst ? strrchr(dst, ':') : NULL;
	if (!colon || n < 1 || n > MAXN) {
		fprintf(stderr, "srt-sink-many: -c HOST:PORT and -n 1..%d are required\n", MAXN);
		return 2;
	}
	char host[256];
	snprintf(host, sizeof host, "%.*s", (int)(colon - dst), dst);
	struct addrinfo hints = {.ai_family = AF_INET, .ai_socktype = SOCK_DGRAM}, *ai;
	if (getaddrinfo(host, colon + 1, &hints, &ai) != 0) {
		fprintf(stderr, "srt-sink-many: cannot resolve %s\n", host);
		return 1;
	}
	signal(SIGINT, on_sig);
	signal(SIGTERM, on_sig);
	srt_startup();
	const char *pass = getenv("SRT_PASSPHRASE");
	int eid = srt_epoll_create();
	struct caller *c = calloc(n, sizeof *c);
	int opened = 0, no = 0;
	unsigned long long lost = 0, dropped = 0, total = 0;
	double t0 = now(), next_open = t0, next_stats = t0 + stats_s, end = secs ? t0 + secs : 0;
	char buf[1500];
	while (!stop && (!end || now() < end)) {
		if (opened < n && now() >= next_open) {
			SRTSOCKET s = srt_create_socket();
			srt_setsockflag(s, SRTO_LATENCY, &latency, sizeof latency);
			srt_setsockflag(s, SRTO_RCVSYN, &no, sizeof no);
			if (pass && *pass)
				srt_setsockflag(s, SRTO_PASSPHRASE, pass, strlen(pass));
			int ev = SRT_EPOLL_IN | SRT_EPOLL_OUT | SRT_EPOLL_ERR;
			srt_epoll_add_usock(eid, s, &ev);
			srt_connect(s, ai->ai_addr, ai->ai_addrlen);
			hput(s, opened);
			c[opened++].s = s;
			next_open += ramp_ms / 1e3;
		}
		SRT_EPOLL_EVENT evs[256];
		int k = srt_epoll_uwait(eid, evs, 256, 20);
		for (int i = 0; i < k; i++) {
			int j = hget(evs[i].fd);
			if (j < 0)
				continue;
			SRT_SOCKSTATUS st = srt_getsockstate(c[j].s);
			if (st == SRTS_BROKEN || st == SRTS_CLOSED || st == SRTS_NONEXIST) {
				if (c[j].state != 2) {
					c[j].state = 2;
					srt_epoll_remove_usock(eid, c[j].s);
				}
				continue;
			}
			if (st == SRTS_CONNECTED && c[j].state == 0) {
				c[j].state = 1;
				int ev = SRT_EPOLL_IN | SRT_EPOLL_ERR;
				srt_epoll_update_usock(eid, c[j].s, &ev);
			}
			int r;
			while ((r = srt_recvmsg(c[j].s, buf, sizeof buf)) > 0) {
				c[j].bytes += r;
				c[j].bytes_iv += r;
			}
		}
		if (now() >= next_stats) {
			int up = 0, broken = 0, conn = 0;
			unsigned long long iv = 0, minb = ~0ULL, l = 0, d = 0;
			for (int j = 0; j < opened; j++) {
				if (c[j].state == 1) {
					SRT_TRACEBSTATS p;
					if (srt_bstats(c[j].s, &p, 1) == 0) {
						l += p.pktRcvLoss;
						d += p.pktRcvDrop;
					}
					up++;
					if (c[j].bytes_iv < minb)
						minb = c[j].bytes_iv;
				}
				broken += c[j].state == 2;
				conn += c[j].state == 0;
				iv += c[j].bytes_iv;
				c[j].bytes_iv = 0;
			}
			lost += l;
			dropped += d;
			total += iv;
			fprintf(stderr, "%.3f up=%d broken=%d connecting=%d rx_bps=%.0f min_caller_bps=%.0f lost=%llu dropped=%llu\n",
				now(), up, broken, conn, iv * 8.0 / stats_s, up ? minb * 8.0 / stats_s : 0.0, l, d);
			next_stats += stats_s;
		}
	}
	int up = 0, broken = 0;
	for (int j = 0; j < opened; j++) {
		up += c[j].state == 1;
		broken += c[j].state == 2;
		srt_close(c[j].s);
	}
	printf("{\"callers\":%d,\"up\":%d,\"broken\":%d,\"seconds\":%.1f,\"bytes\":%llu,\"lost\":%llu,\"dropped\":%llu}\n", opened,
		up, broken, now() - t0, total, lost, dropped);
	freeaddrinfo(ai);
	srt_cleanup();
	return 0;
}
