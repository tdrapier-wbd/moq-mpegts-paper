/*
 * P2-z: one SRT listener serving one source to many callers from one process, the shape a
 * distributor's SRT fan-out takes when it is not one process per receiver. Every caller on the
 * port shares libsrt's one multiplexer (one UDP socket, one send and one receive thread), so the
 * process's threads, not the box's, bound it; run one per port to use more.
 *
 *   srt-fanout -p PORT [-u GROUP:PORT | stdin] [-l LATENCY_MS] [-s STATS_S]
 *
 * The source is TS in 1316-byte datagrams from a UDP group or address (-u), or a byte stream on
 * stdin cut into 1316-byte messages. Each message goes to every connected caller with a
 * non-blocking send; a caller whose send fails is closed and counted. The passphrase, if any, is
 * read from SRT_PASSPHRASE and never printed. Every STATS_S seconds (default 5) a line on stderr:
 * epoch time, callers, messages in, bytes sent, send failures, callers closed.
 *
 *   cc -O2 -o srt-fanout srt-fanout.c $(pkg-config --cflags --libs srt)
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <signal.h>
#include <srt/srt.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#define MSG 1316
#define MAXC 4096

static volatile sig_atomic_t stop;
static void on_sig(int s) { (void)s; stop = 1; }

static double now(void)
{
	struct timeval tv;
	gettimeofday(&tv, NULL);
	return tv.tv_sec + tv.tv_usec / 1e6;
}

static int udp_in(const char *spec)
{
	char host[256];
	const char *colon = strrchr(spec, ':');
	if (!colon || (size_t)(colon - spec) >= sizeof host)
		return -1;
	memcpy(host, spec, colon - spec);
	host[colon - spec] = 0;
	int fd = socket(AF_INET, SOCK_DGRAM, 0), one = 1, rcv = 8 << 20;
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
	setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcv, sizeof rcv);
	struct sockaddr_in sa = {.sin_family = AF_INET, .sin_port = htons(atoi(colon + 1))};
	struct in_addr ia;
	inet_pton(AF_INET, host, &ia);
	int mcast = IN_MULTICAST(ntohl(ia.s_addr));
	sa.sin_addr.s_addr = mcast ? ia.s_addr : htonl(INADDR_ANY);
	if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0)
		return -1;
	if (mcast) {
		struct ip_mreq mr = {.imr_multiaddr = ia, .imr_interface.s_addr = htonl(INADDR_ANY)};
		if (setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mr, sizeof mr) < 0)
			return -1;
	}
	struct timeval tv = {0, 200000};
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
	return fd;
}

static ssize_t read_msg(int fd, int is_udp, char *buf)
{
	if (is_udp)
		return recv(fd, buf, MSG, 0);
	size_t got = 0;
	while (got < MSG) {
		ssize_t r = read(fd, buf + got, MSG - got);
		if (r <= 0)
			return got ? (ssize_t)got : r;
		got += r;
	}
	return got;
}

int main(int argc, char **argv)
{
	int port = 0, latency = 120, stats_s = 5, opt;
	const char *udp = NULL;
	while ((opt = getopt(argc, argv, "p:u:l:s:")) != -1) {
		switch (opt) {
		case 'p': port = atoi(optarg); break;
		case 'u': udp = optarg; break;
		case 'l': latency = atoi(optarg); break;
		case 's': stats_s = atoi(optarg); break;
		default:
			fprintf(stderr, "usage: srt-fanout -p PORT [-u GROUP:PORT] [-l LATENCY_MS] [-s STATS_S]\n");
			return 2;
		}
	}
	if (!port) {
		fprintf(stderr, "srt-fanout: -p PORT is required\n");
		return 2;
	}
	signal(SIGINT, on_sig);
	signal(SIGTERM, on_sig);
	signal(SIGPIPE, SIG_IGN);
	int in = udp ? udp_in(udp) : 0;
	if (in < 0) {
		fprintf(stderr, "srt-fanout: cannot open %s: %s\n", udp, strerror(errno));
		return 1;
	}

	srt_startup();
	SRTSOCKET ls = srt_create_socket();
	int no = 0;
	srt_setsockflag(ls, SRTO_LATENCY, &latency, sizeof latency);
	srt_setsockflag(ls, SRTO_RCVSYN, &no, sizeof no);
	const char *pass = getenv("SRT_PASSPHRASE");
	if (pass && *pass && srt_setsockflag(ls, SRTO_PASSPHRASE, pass, strlen(pass)) == SRT_ERROR) {
		fprintf(stderr, "srt-fanout: passphrase rejected: %s\n", srt_getlasterror_str());
		return 1;
	}
	struct sockaddr_in sa = {.sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_ANY)};
	if (srt_bind(ls, (struct sockaddr *)&sa, sizeof sa) == SRT_ERROR || srt_listen(ls, 1024) == SRT_ERROR) {
		fprintf(stderr, "srt-fanout: listen on %d: %s\n", port, srt_getlasterror_str());
		return 1;
	}
	int eid = srt_epoll_create(), lev = SRT_EPOLL_IN;
	srt_epoll_add_usock(eid, ls, &lev);

	static SRTSOCKET cl[MAXC];
	int nc = 0;
	unsigned long long msgs = 0, bytes = 0, fails = 0, closed = 0;
	char buf[MSG];
	double next = now() + stats_s;
	fprintf(stderr, "srt-fanout: listening on %d, latency %d ms, %s, source %s\n", port, latency,
		pass && *pass ? "encrypted" : "clear", udp ? udp : "stdin");
	while (!stop) {
		SRT_EPOLL_EVENT ev[16];
		while (srt_epoll_uwait(eid, ev, 16, 0) > 0) {
			SRTSOCKET s;
			while ((s = srt_accept(ls, NULL, NULL)) != SRT_INVALID_SOCK) {
				if (nc == MAXC) {
					srt_close(s);
					continue;
				}
				srt_setsockflag(s, SRTO_SNDSYN, &no, sizeof no);
				cl[nc++] = s;
			}
		}
		ssize_t r = read_msg(in, udp != NULL, buf);
		if (r < 0 && udp && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR))
			goto tick;
		if (r <= 0)
			break;
		msgs++;
		for (int i = 0; i < nc;) {
			if (srt_sendmsg2(cl[i], buf, (int)r, NULL) == SRT_ERROR) {
				fails++;
				if (srt_getsockstate(cl[i]) != SRTS_CONNECTED) {
					srt_close(cl[i]);
					cl[i] = cl[--nc];
					closed++;
					continue;
				}
			} else {
				bytes += r;
			}
			i++;
		}
	tick:
		if (now() >= next) {
			fprintf(stderr, "%.3f callers=%d msgs=%llu bytes=%llu send_fail=%llu closed=%llu\n", now(), nc,
				msgs, bytes, fails, closed);
			next += stats_s;
		}
	}
	for (int i = 0; i < nc; i++)
		srt_close(cl[i]);
	srt_close(ls);
	srt_cleanup();
	return 0;
}
