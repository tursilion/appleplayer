// dectest.c - the CPlayerTest.c decoder vectors, run against player.s
#include <stdio.h>
#include <string.h>

void __fastcall__ test_stream(const unsigned char *p);
unsigned char test_get(void);
unsigned char test_ended(void);

static const unsigned char inline1[] = { 0x07, '1','2','3','4','5','6','7','8', 0xc0,0x00,0x00 };
static const unsigned char inline2[] = { 0x20, '1','2','3','4','5','6','7','8','9','0','9','8','7','6','5','4','3','2','1','0','1','2','3','4','5','6','7','8','9','0','9','8','7', 0xc0,0x00,0x00 };
static const unsigned char rle[] = { 0x45, '1', 0xc0,0x00,0x00 };
static const unsigned char rle32[] = { 0x60, '1','2','3','4', 0xc0,0x00,0x00 };
static const unsigned char rle16[] = { 0x82, '1','2', 0xc0,0x00,0x00 };
static const unsigned char rle24[] = { 0xa1, '1','2','3', 0xc0,0x00,0x00 };
static const unsigned char backref[] = { 0xc4, 0x00, 0x05, 0xc0,0x00,0x00, '1','2','3','4','5','6','7','8' };
static const unsigned char backref2[] = { 0xe0, 0x00, 0x05, 0xc0,0x00,0x00, '1','2','3','4','5','6','7','8','9','0',
    '9','8','7','6','5','4','3','2','1','0','1','2','3','4','5','6','7','8','9','0','9','8','7','6','5','4' };
// a backward reference followed by more data, to exercise a negative offset
static const unsigned char backneg[] = { 0x03, 'A','B','C','D', 0xc0, 0xff, 0xfb, 0xc0,0x00,0x00 };

static int fails;

static void run(const char *name, const unsigned char *buf, const char *expect) {
    char got[80];
    unsigned char n = 0, x;
    test_stream(buf);
    for (;;) {
        x = test_get();
        if (test_ended()) break;
        if (n < sizeof(got) - 1) got[n++] = x;
    }
    got[n] = 0;
    if (strcmp(got, expect)) {
        printf("FAIL %s: got '%s' expected '%s'\n", name, got, expect);
        ++fails;
    } else {
        printf("ok   %s\n", name);
    }
}

int main(void) {
    run("Inline(8)", inline1, "12345678");
    run("Inline2(33)", inline2, "123456789098765432101234567890987");
    run("RLE(8)", rle, "11111111");
    run("RLE32(8)", rle32, "12341234");
    run("RLE16(8)", rle16, "12121212");
    run("RLE24(9)", rle24, "123123123");
    run("BackRef(8)", backref, "12345678");
    run("BackRef2(36)", backref2, "123456789098765432101234567890987654");
    run("BackRefNeg", backneg, "ABCDABCD");
    printf("%d failures\n", fails);
    return fails;
}
