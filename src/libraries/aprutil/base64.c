#include <stddef.h>
#include <string.h>

static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

int apr_base64_encode_len(int len)
{
    if (len < 0)
        return 1;
    return ((len + 2) / 3) * 4 + 1;
}

int apr_base64_encode_binary(char *encoded, const unsigned char *string, int len)
{
    int i = 0;
    int out = 0;
    if (!encoded || !string || len < 0)
        return 0;
    while (i + 2 < len) {
        encoded[out++] = alphabet[string[i] >> 2];
        encoded[out++] = alphabet[((string[i] & 3) << 4) | (string[i + 1] >> 4)];
        encoded[out++] = alphabet[((string[i + 1] & 15) << 2) | (string[i + 2] >> 6)];
        encoded[out++] = alphabet[string[i + 2] & 63];
        i += 3;
    }
    if (i < len) {
        encoded[out++] = alphabet[string[i] >> 2];
        if (i + 1 < len) {
            encoded[out++] = alphabet[((string[i] & 3) << 4) | (string[i + 1] >> 4)];
            encoded[out++] = alphabet[(string[i + 1] & 15) << 2];
            encoded[out++] = '=';
        } else {
            encoded[out++] = alphabet[(string[i] & 3) << 4];
            encoded[out++] = '=';
            encoded[out++] = '=';
        }
    }
    encoded[out] = 0;
    return out;
}

static int decode_value(unsigned char c)
{
    if (c >= 'A' && c <= 'Z')
        return c - 'A';
    if (c >= 'a' && c <= 'z')
        return c - 'a' + 26;
    if (c >= '0' && c <= '9')
        return c - '0' + 52;
    if (c == '+')
        return 62;
    if (c == '/')
        return 63;
    return -1;
}

int apr_base64_decode_len(const char *encoded)
{
    if (!encoded)
        return 0;
    return (int)((strlen(encoded) / 4) * 3 + 1);
}

int apr_base64_decode(char *decoded, const char *encoded)
{
    int value = 0;
    int bits = 0;
    int out = 0;
    const unsigned char *p;
    if (!decoded || !encoded)
        return -1;
    for (p = (const unsigned char *)encoded; *p; ++p) {
        int digit;
        if (*p == '=')
            break;
        digit = decode_value(*p);
        if (digit < 0)
            continue;
        value = (value << 6) | digit;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            decoded[out++] = (char)((value >> bits) & 0xff);
            value &= (1 << bits) - 1;
        }
    }
    decoded[out] = 0;
    return out;
}
