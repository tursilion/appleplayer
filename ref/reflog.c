// Host-side reference: runs the portable CPlayer (SN mode) on an SBF file and
// prints the per-frame state of the two AY-3-8910s after the same SN->AY
// translation the 6502 player performs. The 6502 build under sim65 prints the
// same format, so the two outputs can be diffed.
//
// Build: gcc -O2 -DBUILD_PC -DUSE_SN_PSG -o reflog reflog.c CPlayerCommon.c

#include <stdio.h>
#include <stdlib.h>

static void snwrite(unsigned char b);
#define WRITE_BYTE_TO_SOUND_CHIP(act, chan, byte) snwrite(byte)
#include "CPlayer.c"

// --- SN -> AY translation model (must match player.s) ---

static unsigned char ay[2][16];
static int layout;              // 0 single-AY safe, 1 balanced

// per SN tone channel: chip, tone fine register, volume register
static const int lchip[2][3] = { {0,0,0}, {0,1,0} };
static const int ltreg[2][3] = { {0,2,4}, {0,2,2} };
static const int ltvol[2][3] = { {8,9,10}, {8,9,9} };
static const unsigned char lmix1[2] = { 0x38, 0x3c };
static const unsigned char lmix2[2] = { 0x3f, 0x3d };
static const unsigned char lmixw[2] = { 0x37, 0x35 };
static const unsigned char lmixp[2] = { 0x3e, 0x3c };
static int latch;           // SN latched channel 0-3
static int snN[3];          // raw SN tone periods
static int toneP[3];        // converted AY periods (0 until written)
static int noise;           // SN noise byte, low 3 bits

static const unsigned char perLo[3] = { 137 & 0xff, 274 & 0xff, 549 & 0xff };
static const unsigned char perHi[3] = { 137 >> 8, 274 >> 8, 549 >> 8 };
static const unsigned char npTab[3] = { 9, 18, 31 };

static int conv(int n) {
    if (n == 0) n = 1024;
    return (8 * n + 7) / 14;    // round(n * 4/7)
}

static void applyNoise(void) {
    int rate = noise & 3;
    if (noise & 4) {
        // white noise -> AY2 noise generator on channel A
        int np;
        if (rate < 3) {
            np = npTab[rate];
        } else {
            np = toneP[2];
            if (np > 31) np = 31;
            if (np < 1) np = 1;
        }
        ay[1][6] = np;
        ay[1][7] = lmixw[layout];
    } else {
        // periodic noise -> square tone on AY2 channel A
        int p;
        if (rate < 3) {
            p = perLo[rate] | (perHi[rate] << 8);
        } else {
            p = toneP[2] * 15;
            if (p > 4095) p = 4095;
        }
        ay[1][0] = p & 0xff;
        ay[1][1] = p >> 8;
        ay[1][7] = lmixp[layout];
    }
}

static void snwrite(unsigned char b) {
    if (b & 0x80) {
        latch = (b >> 5) & 3;
        if (b & 0x10) {
            int lvl = 15 - (b & 0x0f);
            if (latch < 3) ay[lchip[layout][latch]][ltvol[layout][latch]] = lvl;
            else ay[1][8] = lvl;
        } else if (latch < 3) {
            snN[latch] = (snN[latch] & 0x3f0) | (b & 0x0f);
        } else {
            noise = b & 7;
            applyNoise();
        }
    } else if (latch < 3) {
        snN[latch] = (snN[latch] & 0x0f) | ((b & 0x3f) << 4);
        toneP[latch] = conv(snN[latch]);
        ay[lchip[layout][latch]][ltreg[layout][latch]] = toneP[latch] & 0xff;
        ay[lchip[layout][latch]][ltreg[layout][latch] + 1] = toneP[latch] >> 8;
        if (latch == 2 && (noise & 3) == 3) applyNoise();
    }
}

static unsigned char buf[65536];

int main(int argc, char *argv[]) {
    if (argc < 2) {
        fprintf(stderr, "usage: reflog file.sbf [song# [layout]]\n");
        return 1;
    }
    FILE *fp = fopen(argv[1], "rb");
    if (!fp) { perror(argv[1]); return 1; }
    fread(buf, 1, sizeof(buf), fp);
    fclose(fp);

    layout = argc > 3 ? atoi(argv[3]) : 0;
    ay[0][7] = lmix1[layout];
    ay[1][7] = lmix2[layout];
    StartSong(buf, argc > 2 ? atoi(argv[2]) : 0);

    unsigned frame = 0;
    int act;
    do {
        SongLoop();
        act = songActive & SONGACTIVEACTIVE;
        printf("%04X:", frame++);
        for (int i = 0; i < 11; ++i) printf(" %02X", ay[0][i]);
        printf(" |");
        for (int i = 0; i < 11; ++i) printf(" %02X", ay[1][i]);
        printf("\n");
    } while (act && frame < 0x8000);
    return 0;
}
