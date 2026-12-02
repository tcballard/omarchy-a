/*
 * Minimal raw QMUX/QMI probe for /dev/cdc-wdm0 on iPhone 6 (N61 / MDM9625M)
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int qmi_xfer(int fd, uint8_t svc, uint8_t cid, uint16_t txid, uint16_t msgid,
                    const uint8_t *tlvs, size_t tlv_len,
                    uint8_t *out, size_t out_cap, int timeout_ms)
{
    uint8_t req[512];
    size_t pos = 0;
    uint16_t qmux_len;

    if (svc == 0) {
        /* QMI_CTL: 1-byte flags, 1-byte txid, 2-byte msgid, 2-byte tlv_len */
        qmux_len = (uint16_t)(5 + 6 + tlv_len);
        req[pos++] = 0x01; /* IF_TYPE_QMI */
        req[pos++] = qmux_len & 0xff;
        req[pos++] = qmux_len >> 8;
        req[pos++] = 0x00; /* ctrl flags: control point */
        req[pos++] = svc;
        req[pos++] = cid;
        req[pos++] = 0x00; /* ctl flags: request */
        req[pos++] = (uint8_t)txid;
        req[pos++] = msgid & 0xff;
        req[pos++] = msgid >> 8;
        req[pos++] = tlv_len & 0xff;
        req[pos++] = tlv_len >> 8;
    } else {
        /* Service: 1-byte flags, 2-byte txid, 2-byte msgid, 2-byte tlv_len */
        qmux_len = (uint16_t)(5 + 7 + tlv_len);
        req[pos++] = 0x01;
        req[pos++] = qmux_len & 0xff;
        req[pos++] = qmux_len >> 8;
        req[pos++] = 0x00;
        req[pos++] = svc;
        req[pos++] = cid;
        req[pos++] = 0x00; /* svc flags: request */
        req[pos++] = txid & 0xff;
        req[pos++] = txid >> 8;
        req[pos++] = msgid & 0xff;
        req[pos++] = msgid >> 8;
        req[pos++] = tlv_len & 0xff;
        req[pos++] = tlv_len >> 8;
    }
    if (tlv_len) {
        memcpy(req + pos, tlvs, tlv_len);
        pos += tlv_len;
    }

    ssize_t w = write(fd, req, pos);
    if (w != (ssize_t)pos) {
        fprintf(stderr, "write failed: %zd (%s)\n", w, strerror(errno));
        return -1;
    }

    for (;;) {
        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int r = poll(&pfd, 1, timeout_ms);
        if (r == 0) {
            fprintf(stderr, "timeout waiting for QMI reply svc=%u msg=%#x\n", svc, msgid);
            return -1;
        }
        if (r < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            return -1;
        }
        ssize_t n = read(fd, out, out_cap);
        if (n < 12) continue;
        if (out[0] != 0x01 || out[4] != svc) continue;
        if (svc == 0) {
            uint16_t rmsg = (uint16_t)(out[8] | (out[9] << 8));
            if (out[7] == (uint8_t)txid && rmsg == msgid) return (int)n;
        } else {
            uint16_t rtx = (uint16_t)(out[7] | (out[8] << 8));
            uint16_t rmsg = (uint16_t)(out[9] | (out[10] << 8));
            if (out[5] == cid && rtx == txid && rmsg == msgid) return (int)n;
        }
    }
}

static const uint8_t *find_tlv(const uint8_t *pkt, int pkt_len, uint8_t svc, uint8_t type, uint16_t *vlen)
{
    int off = (svc == 0) ? 12 : 13;
    while (off + 3 <= pkt_len) {
        uint8_t t = pkt[off];
        uint16_t l = (uint16_t)(pkt[off + 1] | (pkt[off + 2] << 8));
        if (off + 3 + l > pkt_len) break;
        if (t == type) {
            *vlen = l;
            return pkt + off + 3;
        }
        off += 3 + l;
    }
    return NULL;
}

static void print_qmi_result(const char *label, const uint8_t *pkt, int len, uint8_t svc)
{
    uint16_t vl = 0;
    const uint8_t *v = find_tlv(pkt, len, svc, 0x02, &vl);
    if (v && vl >= 4) {
        uint16_t res = (uint16_t)(v[0] | (v[1] << 8));
        uint16_t err = (uint16_t)(v[2] | (v[3] << 8));
        if (res != 0)
            printf("%s: QMI error result=%u err=%#x\n", label, res, err);
    }
}

static const char *svc_name(uint8_t s)
{
    switch (s) {
    case 0: return "CTL";
    case 1: return "WDS";
    case 2: return "DMS";
    case 3: return "NAS";
    case 4: return "QOS";
    case 5: return "WMS";
    case 6: return "PDS";
    case 7: return "AUTH";
    case 8: return "AT";
    case 9: return "VOICE";
    case 11: return "UIM";
    case 12: return "PBM";
    case 16: return "LOC";
    case 17: return "SAR";
    case 24: return "WDA";
    default: return "OTHER";
    }
}

int main(int argc, char **argv)
{
    const char *dev = (argc > 1) ? argv[1] : "/dev/cdc-wdm0";
    int do_scan = (argc > 2 && strcmp(argv[2], "--scan") == 0);

    int fd = open(dev, O_RDWR);
    if (fd < 0) { perror(dev); return 1; }

    uint8_t buf[4096];
    uint16_t ctl_tx = 1, svc_tx = 1;
    uint16_t vl;
    const uint8_t *v;

    /* 1. QMI_CTL Get Version Info */
    int n = qmi_xfer(fd, 0, 0, ctl_tx++, 0x0021, NULL, 0, buf, sizeof(buf), 5000);
    if (n < 0) return 1;
    print_qmi_result("CTL_GET_VERSION_INFO", buf, n, 0);
    v = find_tlv(buf, n, 0, 0x01, &vl);
    if (v && vl >= 1) {
        uint8_t cnt = v[0];
        printf("QMI Services (%u):", cnt);
        for (int i = 0; i < cnt && 1 + i * 5 + 4 < vl; i++) {
            uint8_t st = v[1 + i * 5];
            uint16_t maj = (uint16_t)(v[2 + i * 5] | (v[3 + i * 5] << 8));
            uint16_t min = (uint16_t)(v[4 + i * 5] | (v[5 + i * 5] << 8));
            printf(" %s(%u)=%u.%u", svc_name(st), st, maj, min);
        }
        printf("\n");
    }

    /* 2. Allocate DMS (2) client ID */
    uint8_t alloc_dms[4] = { 0x01, 0x01, 0x00, 0x02 };
    n = qmi_xfer(fd, 0, 0, ctl_tx++, 0x0022, alloc_dms, sizeof(alloc_dms), buf, sizeof(buf), 5000);
    if (n < 0) return 1;
    v = find_tlv(buf, n, 0, 0x01, &vl);
    if (!v || vl < 2) { fprintf(stderr, "Failed to alloc DMS CID\n"); return 1; }
    uint8_t dms_cid = v[1];
    printf("Allocated DMS CID=%u\n", dms_cid);

    /* DMS Manufacturer, Model, Revision */
    struct { uint16_t id; const char *name; } dms_str[] = {
        { 0x0021, "Manufacturer" },
        { 0x0022, "Model" },
        { 0x0023, "Revision" },
    };
    for (size_t i = 0; i < 3; i++) {
        n = qmi_xfer(fd, 2, dms_cid, svc_tx++, dms_str[i].id, NULL, 0, buf, sizeof(buf), 5000);
        if (n > 0) {
            v = find_tlv(buf, n, 2, 0x01, &vl);
            if (v) printf("DMS %s: %.*s\n", dms_str[i].name, (int)vl, (const char *)v);
        }
    }

    /* DMS Operating Mode */
    n = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x002D, NULL, 0, buf, sizeof(buf), 5000);
    if (n > 0) {
        int off = 13;
        printf("DMS_GET_OP_MODE raw TLVs (len=%d):", n);
        while (off + 3 <= n) {
            uint8_t t = buf[off];
            uint16_t l = (uint16_t)(buf[off + 1] | (buf[off + 2] << 8));
            if (off + 3 + l > n) break;
            printf(" [t=%#x l=%u:", t, l);
            for (int k = 0; k < l; k++) printf("%02x", buf[off + 3 + k]);
            printf("]");
            off += 3 + l;
        }
        printf("\n");
        v = find_tlv(buf, n, 2, 0x01, &vl);
        if (v && vl >= 1) {
            const char *modes[] = { "ONLINE", "LOW_POWER", "FACTORY_TEST", "OFFLINE", "RESETTING", "SHUTTING_DOWN", "PERSISTENT_LPM" };
            printf("DMS Operating Mode: %u (%s)\n", v[0], v[0] < 7 ? modes[v[0]] : "UNKNOWN");
            if (do_scan && v[0] != 0 && v[0] != 8) {
                /* Try ONLINE (0) with optional TLV 0x10 = 0, 1, 2 */
                for (uint8_t t10 = 0; t10 <= 2; t10++) {
                    uint8_t tlvs[8] = { 0x01, 0x01, 0x00, 0x00, 0x10, 0x01, 0x00, t10 };
                    int rn = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x002E, tlvs, sizeof(tlvs), buf, sizeof(buf), 5000);
                    if (rn > 0) {
                        printf("DMS_SET_OP_MODE(0, tlv10=%u) raw (%d):", t10, rn);
                        for (int k = 0; k < rn; k++) printf(" %02x", buf[k]);
                        printf("\n");
                    }
                }
                /* Try mode 7 (MODE_ONLY_LPM / CAMP_ONLY?) and mode 8 (NET_TEST_GW) */
                uint8_t modes_try[] = { 7, 8 };
                for (size_t mi = 0; mi < 2; mi++) {
                    uint8_t tlvs[4] = { 0x01, 0x01, 0x00, modes_try[mi] };
                    int rn = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x002E, tlvs, sizeof(tlvs), buf, sizeof(buf), 5000);
                    if (rn > 0) {
                        printf("DMS_SET_OP_MODE(%u) raw (%d):", modes_try[mi], rn);
                        for (int k = 0; k < rn; k++) printf(" %02x", buf[k]);
                        printf("\n");
                    }
                }
                sleep(2);
                /* Re-read operating mode */
                int rn = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x002D, NULL, 0, buf, sizeof(buf), 5000);
                if (rn > 0) {
                    v = find_tlv(buf, rn, 2, 0x01, &vl);
                    if (v && vl >= 1) printf("DMS Operating Mode after: %u\n", v[0]);
                }
            }
        }
    }

    /* DMS Device Serial Numbers (IMEI) */
    n = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x0025, NULL, 0, buf, sizeof(buf), 5000);
    if (n > 0) {
        v = find_tlv(buf, n, 2, 0x11, &vl);
        if (v) printf("DMS IMEI: %.*s\n", (int)vl, (const char *)v);
        v = find_tlv(buf, n, 2, 0x12, &vl);
        if (v) printf("DMS MEID: %.*s\n", (int)vl, (const char *)v);
    }

    /* DMS Get Device Capabilities (0x0020), Power State (0x0026), Time (0x002A), Activation State (0x0031) */
    struct { uint16_t id; const char *name; } dms_diag[] = {
        { 0x0020, "DMS_GET_CAP" },
        { 0x0026, "DMS_GET_PWR" },
        { 0x002A, "DMS_GET_TIME" },
        { 0x0031, "DMS_GET_ACT" },
    };
    for (size_t i = 0; i < 4; i++) {
        n = qmi_xfer(fd, 2, dms_cid, svc_tx++, dms_diag[i].id, NULL, 0, buf, sizeof(buf), 3000);
        if (n > 0) {
            printf("%s (len=%d):", dms_diag[i].name, n);
            int off = 13;
            while (off + 3 <= n) {
                uint8_t t = buf[off];
                uint16_t l = (uint16_t)(buf[off + 1] | (buf[off + 2] << 8));
                if (off + 3 + l > n) break;
                printf(" [t=%#x l=%u:", t, l);
                for (int k = 0; k < l && k < 16; k++) printf("%02x", buf[off + 3 + k]);
                printf("]");
                off += 3 + l;
            }
            printf("\n");
        }
    }

    /* DMS Band Capability */
    n = qmi_xfer(fd, 2, dms_cid, svc_tx++, 0x0045, NULL, 0, buf, sizeof(buf), 5000);
    if (n > 0) {
        v = find_tlv(buf, n, 2, 0x01, &vl);
        if (v && vl >= 8) {
            uint64_t b = 0;
            memcpy(&b, v, 8);
            printf("DMS Band Cap: %#llx\n", (unsigned long long)b);
        }
        v = find_tlv(buf, n, 2, 0x10, &vl);
        if (v && vl >= 8) {
            uint64_t lte = 0;
            memcpy(&lte, v, 8);
            printf("DMS LTE Band Cap: %#llx\n", (unsigned long long)lte);
        }
    }

    /* UIM (11) Get Card Status */
    uint8_t alloc_uim[4] = { 0x01, 0x01, 0x00, 0x0B };
    n = qmi_xfer(fd, 0, 0, ctl_tx++, 0x0022, alloc_uim, sizeof(alloc_uim), buf, sizeof(buf), 5000);
    if (n > 0) {
        v = find_tlv(buf, n, 0, 0x01, &vl);
        if (v && vl >= 2) {
            uint8_t uim_cid = v[1];
            n = qmi_xfer(fd, 11, uim_cid, svc_tx++, 0x002F, NULL, 0, buf, sizeof(buf), 5000);
            if (n > 0) {
                v = find_tlv(buf, n, 11, 0x10, &vl);
                if (v && vl >= 10) {
                    const char *cs[] = { "ABSENT", "PRESENT", "ERROR" };
                    uint8_t ncards = v[8];
                    uint8_t cstate = v[9];
                    printf("UIM Card Status: slots=%u slot0=%u (%s)\n",
                           ncards, cstate, cstate < 3 ? cs[cstate] : "UNKNOWN");
                }
            }
        }
    }

    /* 3. Allocate NAS (3) client ID */
    uint8_t alloc_nas[4] = { 0x01, 0x01, 0x00, 0x03 };
    n = qmi_xfer(fd, 0, 0, ctl_tx++, 0x0022, alloc_nas, sizeof(alloc_nas), buf, sizeof(buf), 5000);
    if (n > 0) {
        v = find_tlv(buf, n, 0, 0x01, &vl);
        if (v && vl >= 2) {
            uint8_t nas_cid = v[1];
            printf("Allocated NAS CID=%u\n", nas_cid);

            /* NAS Get Serving System */
            n = qmi_xfer(fd, 3, nas_cid, svc_tx++, 0x0024, NULL, 0, buf, sizeof(buf), 5000);
            if (n > 0) {
                v = find_tlv(buf, n, 3, 0x01, &vl);
                if (v && vl >= 6) {
                    printf("NAS Serving System: reg_state=%u cs=%u ps=%u radios=%u (rat0=%u)\n",
                           v[0], v[1], v[2], v[4], vl >= 6 ? v[5] : 0);
                }
                v = find_tlv(buf, n, 3, 0x12, &vl);
                if (v && vl >= 5) {
                    uint16_t mcc = (uint16_t)(v[0] | (v[1] << 8));
                    uint16_t mnc = (uint16_t)(v[2] | (v[3] << 8));
                    uint8_t dlen = v[4];
                    printf("NAS Current PLMN: MCC=%03u MNC=%02u desc=\"%.*s\"\n",
                           mcc, mnc, (int)(dlen <= vl - 5 ? dlen : vl - 5), (const char *)(v + 5));
                }
            }

            /* NAS Get Signal Info (0x004F), RF Band Info (0x0031), Sys Info (0x004D), Cell Location Info (0x0043) */
            struct { uint16_t id; const char *name; } nas_diag[] = {
                { 0x004F, "NAS_GET_SIGNAL_INFO" },
                { 0x0031, "NAS_GET_RF_BAND_INFO" },
                { 0x004D, "NAS_GET_SYS_INFO" },
                { 0x0043, "NAS_GET_CELL_LOC" },
            };
            for (size_t i = 0; i < 4; i++) {
                n = qmi_xfer(fd, 3, nas_cid, svc_tx++, nas_diag[i].id, NULL, 0, buf, sizeof(buf), 5000);
                if (n > 0) {
                    printf("%s (len=%d):", nas_diag[i].name, n);
                    int off = 13;
                    while (off + 3 <= n) {
                        uint8_t t = buf[off];
                        uint16_t l = (uint16_t)(buf[off + 1] | (buf[off + 2] << 8));
                        if (off + 3 + l > n) break;
                        printf(" [t=%#x l=%u:", t, l);
                        for (int k = 0; k < l && k < 24; k++) printf("%02x", buf[off + 3 + k]);
                        if (l > 24) printf("...");
                        printf("]");
                        off += 3 + l;
                    }
                    printf("\n");
                }
            }

            if (do_scan) {
                /* Scan LTE (0x04) first — much faster than all-RAT scan */
                printf("Starting NAS Network Scan (LTE, up to 90s)...\n");
                fflush(stdout);
                uint8_t scan_tlv[4] = { 0x10, 0x01, 0x00, 0x04 };
                n = qmi_xfer(fd, 3, nas_cid, svc_tx++, 0x0021, scan_tlv, sizeof(scan_tlv), buf, sizeof(buf), 90000);
                if (n > 0) {
                    print_qmi_result("NAS_NETWORK_SCAN", buf, n, 3);
                    v = find_tlv(buf, n, 3, 0x10, &vl);
                    if (v && vl >= 2) {
                        uint16_t cnt = (uint16_t)(v[0] | (v[1] << 8));
                        printf("Found %u cellular networks:\n", cnt);
                        int pos = 2;
                        for (uint16_t i = 0; i < cnt && pos + 6 <= vl; i++) {
                            uint16_t mcc = (uint16_t)(v[pos] | (v[pos + 1] << 8));
                            uint16_t mnc = (uint16_t)(v[pos + 2] | (v[pos + 3] << 8));
                            uint8_t st = v[pos + 4];
                            uint8_t dlen = v[pos + 5];
                            pos += 6;
                            if (pos + dlen > vl) break;
                            printf("  [%u] MCC=%03u MNC=%02u status=%#x desc=\"%.*s\"\n",
                                   i, mcc, mnc, st, (int)dlen, (const char *)(v + pos));
                            pos += dlen;
                        }
                    } else {
                        printf("No TLV 0x10 in scan reply (len=%d)\n", n);
                    }
                }
            }
        }
    }

    close(fd);
    return 0;
}
