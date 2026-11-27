/* SPDX-License-Identifier: MIT */
#import <Carbon/Carbon.h>
#include <string.h>

// Keycap geometry in quarter-key units. The legacy Apple Pro types identify
// the ANSI, ISO and JIS arrangements; coordinates are independent of language.
typedef struct KeyRow {
    int16_t x, y;
    const uint8_t *keys;
    const uint8_t *widths;
    uint8_t count;
} KeyRow;

#define ROW(x,y,codes,widths) {x,y,codes,widths,sizeof(codes)}
static const uint8_t functionKeys[] = {53,122,120,99,118,96,97,98,100,101,109,103,111,105,107,113};
static const uint8_t functionWidths[] = {6,4,4,4,6,4,4,4,6,4,4,4,5,4,4,4};
static const uint8_t numberKeys[] = {50,18,19,20,21,23,22,26,28,25,29,27,24,51};
static const uint8_t numberWidths[] = {4,4,4,4,4,4,4,4,4,4,4,4,4,8};
static const uint8_t upperKeys[] = {48,12,13,14,15,17,16,32,34,31,35,33,30,42};
static const uint8_t upperWidths[] = {6,4,4,4,4,4,4,4,4,4,4,4,4,6};
static const uint8_t homeKeys[] = {57,0,1,2,3,5,4,38,40,37,41,39,36};
static const uint8_t homeWidths[] = {7,4,4,4,4,4,4,4,4,4,4,4,9};
static const uint8_t lowerKeys[] = {56,6,7,8,9,11,45,46,43,47,44,60};
static const uint8_t lowerWidths[] = {9,4,4,4,4,4,4,4,4,4,4,11};
static const uint8_t lowerISOKeys[] = {56,10,6,7,8,9,11,45,46,43,47,44,60};
static const uint8_t lowerISOWidths[] = {5,4,4,4,4,4,4,4,4,4,4,4,11};
static const uint8_t numberJISKeys[] = {50,18,19,20,21,23,22,26,28,25,29,27,24,93,51};
static const uint8_t lowerJISKeys[] = {56,6,7,8,9,11,45,46,43,47,44,94,60};
static const uint8_t lowerJISWidths[] = {9,4,4,4,4,4,4,4,4,4,4,4,7};
static const uint8_t bottomKeys[] = {59,58,55,49,54,61,62};
static const uint8_t bottomWidths[] = {6,5,5,28,5,5,6};
static const uint8_t bottomJISKeys[] = {59,58,55,102,49,104,54,61,62};
static const uint8_t bottomJISWidths[] = {6,5,5,5,18,5,5,5,6};
static const uint8_t topNav[] = {114,115,116}, midNav[] = {117,119,121};
static const uint8_t upNav[] = {126}, bottomNav[] = {123,125,124};
static const uint8_t topPad[] = {71,75,67,78}, highPad[] = {89,91,92,69};
static const uint8_t midPad[] = {86,87,88}, lowPad[] = {83,84,85,76};
static const uint8_t bottomPad[] = {82,65}, bottomPadWidths[] = {8,4};
static const KeyRow rows[] = {
    ROW(0,0,functionKeys,functionWidths), ROW(0,6,numberKeys,numberWidths),
    ROW(0,10,upperKeys,upperWidths), ROW(0,14,homeKeys,homeWidths),
    ROW(0,18,lowerKeys,lowerWidths), ROW(0,22,bottomKeys,bottomWidths),
    ROW(62,6,topNav,NULL), ROW(62,10,midNav,NULL), ROW(66,18,upNav,NULL),
    ROW(62,22,bottomNav,NULL), ROW(76,6,topPad,NULL), ROW(76,10,highPad,NULL),
    ROW(76,14,midPad,NULL), ROW(76,18,lowPad,NULL), ROW(76,22,bottomPad,bottomPadWidths),
};
#undef ROW

CFDataRef KLCreateKCAPDataForKbdType(CFAllocatorRef allocator, int16_t keyboardType) {
    enum { ansi = 204, iso = 205, jis = 206, quarter = 5 };
    if (keyboardType != ansi && keyboardType != iso && keyboardType != jis &&
        keyboardType != LMGetKbdType()) return NULL;
    // Intel clients read this resource as native-endian 16-bit records.
    uint16_t data[9 + 6 * 128] = {0,0,26*quarter,92*quarter,0,0,0,0,0};
    size_t cursor = 9;
    for (size_t i = 0; i < sizeof(rows)/sizeof(*rows); ++i) {
        KeyRow row = rows[i];
        if (keyboardType == iso && row.keys == lowerKeys)
            row = (KeyRow){row.x,row.y,lowerISOKeys,lowerISOWidths,sizeof(lowerISOKeys)};
        if (keyboardType == jis) {
            if (row.keys == numberKeys)
                row = (KeyRow){row.x,row.y,numberJISKeys,NULL,sizeof(numberJISKeys)};
            else if (row.keys == lowerKeys)
                row = (KeyRow){row.x,row.y,lowerJISKeys,lowerJISWidths,sizeof(lowerJISKeys)};
            else if (row.keys == bottomKeys)
                row = (KeyRow){row.x,row.y,bottomJISKeys,bottomJISWidths,sizeof(bottomJISKeys)};
        }
        int x = row.x;
        for (unsigned j = 0; j < row.count; ++j) {
            uint16_t width = row.widths ? row.widths[j] : 4;
            data[cursor++] = 0; // One rectangular shape point.
            data[cursor++] = (row.keys[j] == 76 ? 8 : 4) * quarter;
            data[cursor++] = width * quarter;
            data[cursor++] = 0; // One key for this shape.
            data[cursor++] = row.keys[j]; // Low byte keycode, high byte modifier mask.
            data[cursor++] = row.y * quarter;
            data[cursor++] = x * quarter;
            x += width;
            ++data[8];
        }
    }
    return CFDataCreate(allocator, (const uint8_t *)data, cursor * sizeof(*data));
}
