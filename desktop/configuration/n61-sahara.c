/*
 * Minimal Qualcomm Sahara v2 loader for Apple iPhone 6 (N61 / MDM9625M Mav10)
 * Usage:
 *   n61-sahara --probe [-d /dev/ttyUSB0]
 *   n61-sahara --dir /tmp/bbfw [-m ID:FILE ...] [-d /dev/ttyUSB0]
 */
#define _DEFAULT_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

#define SAHARA_HELLO_ID        0x01
#define SAHARA_HELLO_RESP_ID   0x02
#define SAHARA_READ_DATA_ID    0x03
#define SAHARA_END_IMAGE_TX_ID 0x04
#define SAHARA_DONE_ID         0x05
#define SAHARA_DONE_RESP_ID    0x06
#define SAHARA_READ_DATA_64_ID 0x12

/* Apple Mav10 custom Sahara commands (mode 0x100) */
#define APPLE_SAHARA_START_REQ 0xA0
#define APPLE_SAHARA_START_RSP 0xA1
#define APPLE_SAHARA_INFO_REQ  0xA2
#define APPLE_SAHARA_TICKET_TX 0xA3
#define APPLE_SAHARA_DONE_ACK  0xA4
#define APPLE_SAHARA_TKT_RESP  0xA5
#define APPLE_SAHARA_TKT_ACK   0xA6

struct __attribute__((packed)) sahara_hdr {
    uint32_t cmd;
    uint32_t len;
};

struct __attribute__((packed)) sahara_hello {
    uint32_t cmd;
    uint32_t len;
    uint32_t version;
    uint32_t version_compat;
    uint32_t max_cmd_len;
    uint32_t mode;
    uint32_t reserved[6];
};

struct __attribute__((packed)) sahara_hello_resp {
    uint32_t cmd;
    uint32_t len;
    uint32_t version;
    uint32_t version_compat;
    uint32_t status;
    uint32_t mode;
    uint32_t reserved[6];
};

struct __attribute__((packed)) sahara_read_data {
    uint32_t image_id;
    uint32_t offset;
    uint32_t length;
};

struct __attribute__((packed)) sahara_read_data_64 {
    uint64_t image_id;
    uint64_t offset;
    uint64_t length;
};

struct __attribute__((packed)) sahara_end_tx {
    uint32_t image_id;
    uint32_t status;
};

struct img_map {
    uint32_t id;
    const char *path;
    uint8_t *data;
    size_t size;
};

static struct img_map maps[32];
static int nmaps = 0;

static const char *default_name(uint32_t id) {
    switch (id) {
    case 2:  return "qdsp6sw.mbn";
    case 6:  return "apps.mbn";
    case 8:  return "qdsp6sw.mbn";
    case 12: return "dsp2.mbn";
    case 13: return "ehostdl.mbn";
    case 16: return "efs1.bin";
    case 17: return "efs2.bin";
    case 20: return "efs3.bin";
    case 21: return "sbl1.mbn";
    case 23: return "rpm.mbn";
    case 25: return "tz.mbn";
    case 28: return "dsp3.mbn";
    case 29: return "acdb.mbn";
    case 30: return "wdt.mbn";
    case 31: return "mba.mbn";
    case 0x43464700: return "bbcfg.mbn";
    default: return NULL;
    }
}

static int open_raw(const char *path) {
    int fd = open(path, O_RDWR | O_NOCTTY);
    if (fd < 0) {
        perror(path);
        return -1;
    }
    struct termios t;
    if (tcgetattr(fd, &t) == 0) {
        cfmakeraw(&t);
        t.c_cflag |= CLOCAL | CREAD;
        t.c_cc[VMIN] = 1;
        t.c_cc[VTIME] = 0;
        tcsetattr(fd, TCSANOW, &t);
    }
    return fd;
}

static int read_exact(int fd, void *buf, size_t n, int timeout_ms) {
    uint8_t *p = buf;
    size_t got = 0;
    while (got < n) {
        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int r = poll(&pfd, 1, timeout_ms);
        if (r == 0) {
            fprintf(stderr, "timeout waiting for %zu bytes (got %zu)\n", n, got);
            return -1;
        }
        if (r < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            return -1;
        }
        ssize_t k = read(fd, p + got, n - got);
        if (k <= 0) {
            fprintf(stderr, "read failed: %zd (%s)\n", k, strerror(errno));
            return -1;
        }
        got += (size_t)k;
    }
    return 0;
}

static int write_all(int fd, const void *buf, size_t n) {
    const uint8_t *p = buf;
    size_t sent = 0;
    while (sent < n) {
        ssize_t k = write(fd, p + sent, n - sent);
        if (k < 0) {
            if (errno == EINTR) continue;
            perror("write");
            return -1;
        }
        sent += (size_t)k;
    }
    return 0;
}

static struct img_map *load_image(uint32_t id, const char *fw_dir) {
    for (int i = 0; i < nmaps; i++) {
        if (maps[i].id == id) {
            if (!maps[i].data) {
                FILE *f = fopen(maps[i].path, "rb");
                if (!f) { perror(maps[i].path); return NULL; }
                fseek(f, 0, SEEK_END);
                long sz = ftell(f);
                fseek(f, 0, SEEK_SET);
                maps[i].data = malloc((size_t)sz);
                maps[i].size = fread(maps[i].data, 1, (size_t)sz, f);
                fclose(f);
                printf("Loaded image_id=%u from %s (%zu bytes)\n", id, maps[i].path, maps[i].size);
            }
            return &maps[i];
        }
    }
    if (fw_dir) {
        const char *name = default_name(id);
        if (name) {
            char *full = malloc(strlen(fw_dir) + strlen(name) + 2);
            sprintf(full, "%s/%s", fw_dir, name);
            struct stat st;
            if (stat(full, &st) == 0 && nmaps < 32) {
                maps[nmaps].id = id;
                maps[nmaps].path = full;
                maps[nmaps].data = NULL;
                maps[nmaps].size = 0;
                nmaps++;
                return load_image(id, NULL);
            }
            free(full);
        }
    }
    return NULL;
}

int main(int argc, char **argv) {
    const char *dev = "/dev/ttyUSB0";
    const char *fw_dir = NULL;
    int probe = 0;
    int timeout_ms = 20000;

    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--probe")) probe = 1;
        else if ((!strcmp(argv[i], "-d") || !strcmp(argv[i], "--device")) && i + 1 < argc) dev = argv[++i];
        else if (!strcmp(argv[i], "--dir") && i + 1 < argc) fw_dir = argv[++i];
        else if ((!strcmp(argv[i], "-m") || !strcmp(argv[i], "--map")) && i + 1 < argc) {
            char *arg = argv[++i];
            char *colon = strchr(arg, ':');
            if (colon && nmaps < 32) {
                *colon = '\0';
                maps[nmaps].id = (uint32_t)strtoul(arg, NULL, 0);
                maps[nmaps].path = colon + 1;
                nmaps++;
            }
        }
    }

    int fd = open_raw(dev);
    if (fd < 0) return 1;

    uint8_t body[2048];
    for (;;) {
        struct sahara_hdr hdr;
        if (read_exact(fd, &hdr, sizeof(hdr), timeout_ms) < 0) return 1;
        if (hdr.len < 8 || hdr.len - 8 > sizeof(body)) {
            fprintf(stderr, "Bad Sahara hdr cmd=%#x len=%u\n", hdr.cmd, hdr.len);
            return 1;
        }
        if (hdr.len > 8 && read_exact(fd, body, hdr.len - 8, timeout_ms) < 0) return 1;

        if (hdr.cmd == SAHARA_HELLO_ID) {
            uint32_t *w = (uint32_t *)body;
            printf("RX HELLO: version=%u compat=%u max_cmd=%u mode=%#x\n",
                   w[0], w[1], w[2], w[3]);
            fflush(stdout);
            struct sahara_hello_resp resp;
            memset(&resp, 0, sizeof(resp));
            resp.cmd = SAHARA_HELLO_RESP_ID;
            resp.len = sizeof(resp);
            resp.version = 2;
            resp.version_compat = 1;
            resp.status = 0;
            resp.mode = w[3];
            if (write_all(fd, &resp, sizeof(resp)) < 0) return 1;
            printf("TX HELLO_RESP: version=2 status=0 mode=%#x\n", resp.mode);
            fflush(stdout);
            continue;
        }

        if (hdr.cmd == APPLE_SAHARA_START_REQ) {
            uint32_t val = hdr.len >= 12 ? *(uint32_t *)body : 0;
            printf("RX APPLE 0xA0: len=%u val=%#x\n", hdr.len, val);
            fflush(stdout);
            uint32_t rsp[3] = { APPLE_SAHARA_START_RSP, 12, 0 };
            if (write_all(fd, rsp, sizeof(rsp)) < 0) return 1;
            printf("TX APPLE 0xA1: len=12 val=0\n");
            fflush(stdout);
            continue;
        }

        if (hdr.cmd == APPLE_SAHARA_INFO_REQ) {
            uint32_t max_tkt = hdr.len >= 12 ? *(uint32_t *)body : 0;
            printf("RX APPLE 0xA2: len=%u max_ticket=%u\n", hdr.len, max_tkt);
            fflush(stdout);
            char tkt_path[512];
            snprintf(tkt_path, sizeof(tkt_path), "%s/bbticket.der", fw_dir ? fw_dir : ".");
            FILE *f = fopen(tkt_path, "rb");
            if (!f) { perror(tkt_path); return 7; }
            fseek(f, 0, SEEK_END);
            long sz = ftell(f);
            fseek(f, 0, SEEK_SET);
            if (sz <= 0 || sz > 0x600) {
                fprintf(stderr, "Bad bbticket size %ld\n", sz);
                fclose(f);
                return 7;
            }
            uint8_t *pkt = malloc(8 + (size_t)sz);
            struct sahara_hdr *th = (struct sahara_hdr *)pkt;
            th->cmd = APPLE_SAHARA_TICKET_TX;
            th->len = (uint32_t)(8 + sz);
            if (fread(pkt + 8, 1, (size_t)sz, f) != (size_t)sz) {
                fprintf(stderr, "Short read on bbticket\n");
                fclose(f);
                free(pkt);
                return 7;
            }
            fclose(f);
            if (write_all(fd, pkt, 8 + (size_t)sz) < 0) { free(pkt); return 1; }
            free(pkt);
            printf("TX APPLE 0xA3: bbticket.der (%ld bytes)\n", sz);
            fflush(stdout);
            continue;
        }

        if (hdr.cmd == APPLE_SAHARA_TKT_RESP) {
            uint32_t *w = (uint32_t *)body;
            printf("RX APPLE 0xA5: len=%u w0=%#x w1=%#x w2=%#x w3=%#x\n",
                   hdr.len, w[0], w[1], w[2], w[3]);
            fflush(stdout);
            struct sahara_hdr ack = { .cmd = APPLE_SAHARA_TKT_ACK, .len = 8 };
            if (write_all(fd, &ack, sizeof(ack)) < 0) return 1;
            printf("TX APPLE 0xA6: len=8\n");
            fflush(stdout);
            continue;
        }

        if (hdr.cmd == APPLE_SAHARA_DONE_ACK) {
            printf("RX APPLE 0xA4: len=%u\n", hdr.len);
            fflush(stdout);
            struct sahara_hdr done = { .cmd = SAHARA_DONE_ID, .len = 8 };
            if (write_all(fd, &done, sizeof(done)) < 0) return 1;
            printf("TX DONE\n");
            fflush(stdout);
            continue;
        }

        uint64_t image_id = 0, offset = 0, length = 0;
        if (hdr.cmd == SAHARA_READ_DATA_ID) {
            struct sahara_read_data *rd = (void *)body;
            image_id = rd->image_id;
            offset = rd->offset;
            length = rd->length;
        } else if (hdr.cmd == SAHARA_READ_DATA_64_ID) {
            struct sahara_read_data_64 *rd = (void *)body;
            image_id = rd->image_id;
            offset = rd->offset;
            length = rd->length;
        } else if (hdr.cmd == SAHARA_END_IMAGE_TX_ID) {
            struct sahara_end_tx *end = (void *)body;
            printf("RX END_IMAGE_TX: image_id=%u status=%#x\n", end->image_id, end->status);
            fflush(stdout);
            if (end->status != 0) return 2;
            struct sahara_hdr done = { .cmd = SAHARA_DONE_ID, .len = 8 };
            if (write_all(fd, &done, sizeof(done)) < 0) return 1;
            printf("TX DONE\n");
            fflush(stdout);
            continue;
        } else if (hdr.cmd == SAHARA_DONE_RESP_ID) {
            uint32_t st = *(uint32_t *)body;
            printf("RX DONE_RESP: image_tx_status=%#x (%s)\n", st,
                   st == 0 ? "MORE_PENDING" : (st == 1 ? "COMPLETE" : "OTHER"));
            fflush(stdout);
            if (st == 1) return 0;
            continue;
        } else {
            printf("RX UNKNOWN cmd=%u len=%u\n", hdr.cmd, hdr.len);
            fflush(stdout);
            return 4;
        }

        if (probe) {
            printf("PROBE READ_DATA: image_id=%llu (%s) offset=%#llx len=%#llx\n",
                   (unsigned long long)image_id,
                   default_name((uint32_t)image_id) ? default_name((uint32_t)image_id) : "unknown",
                   (unsigned long long)offset,
                   (unsigned long long)length);
            fflush(stdout);
            return 0;
        }

        struct img_map *m = load_image((uint32_t)image_id, fw_dir);
        if (!m) {
            if ((image_id == 0x50524f56 || image_id == 0x43414c00) && offset == 0 && length == 0x28) {
                uint32_t hdr40[10];
                memset(hdr40, 0, sizeof(hdr40));
                hdr40[0] = (uint32_t)image_id;
                hdr40[1] = 3; /* header_vsn */
                printf("Sending empty 40-byte MBN header for optional image_id=%#llx\n",
                       (unsigned long long)image_id);
                fflush(stdout);
                if (write_all(fd, hdr40, sizeof(hdr40)) < 0) return 1;
                continue;
            }
            fprintf(stderr, "Missing image_id=%llu (%#llx, %s) off=%#llx len=%#llx\n",
                    (unsigned long long)image_id,
                    (unsigned long long)image_id,
                    default_name((uint32_t)image_id) ? default_name((uint32_t)image_id) : "unknown",
                    (unsigned long long)offset,
                    (unsigned long long)length);
            return 5;
        }
        if (offset + length > m->size) {
            fprintf(stderr, "Range out of bounds for image_id=%llu: %#llx+%#llx > %#zx\n",
                    (unsigned long long)image_id,
                    (unsigned long long)offset,
                    (unsigned long long)length,
                    m->size);
            return 6;
        }
        if (write_all(fd, m->data + offset, (size_t)length) < 0) return 1;
    }
}
