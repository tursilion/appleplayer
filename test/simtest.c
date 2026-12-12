// simtest.c - run the 6502 player under sim65 and print the same per-frame
// AY state as ref/reflog, so the two can be diffed.
#include <stdio.h>
#include <stdlib.h>

extern unsigned char ay1[16], ay2[16];
extern unsigned char songnum, layout;
void __fastcall__ sbf_start(const unsigned char *buf);
unsigned char sbf_loop(void);

static unsigned char buf[0x9000];

int main(int argc, char *argv[]) {
    FILE *fp;
    unsigned frame = 0;
    unsigned char act, i;

    if (argc < 2) {
        printf("usage: simtest file.sbf [song# [layout]]\n");
        return 1;
    }
    fp = fopen(argv[1], "rb");
    if (!fp) {
        printf("can't open %s\n", argv[1]);
        return 1;
    }
    fread(buf, 1, sizeof(buf), fp);
    fclose(fp);

    layout = argc > 3 ? atoi(argv[3]) : 0;
    songnum = argc > 2 ? atoi(argv[2]) : 0;
    sbf_start(buf);
    do {
        act = sbf_loop();
        printf("%04X:", frame++);
        for (i = 0; i < 11; ++i) printf(" %02X", ay1[i]);
        printf(" |");
        for (i = 0; i < 11; ++i) printf(" %02X", ay2[i]);
        printf("\n");
    } while (act && frame < 0x8000);
    return 0;
}
