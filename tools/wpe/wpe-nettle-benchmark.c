#include <nettle/aes.h>
#include <nettle/sha2.h>

#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define BLOCK_BYTES (1024u * 1024u)
#define ROUNDS 64u

static unsigned char source[BLOCK_BYTES];
static unsigned char destination[BLOCK_BYTES];

static double elapsed_seconds(const struct timespec *start,
        const struct timespec *end)
{
    return (double)(end->tv_sec - start->tv_sec) +
        (double)(end->tv_nsec - start->tv_nsec) / 1000000000.0;
}

int main(void)
{
    static const unsigned char key[AES128_KEY_SIZE] = {
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f
    };
    struct aes128_ctx aes;
    struct sha256_ctx sha;
    unsigned char digest[SHA256_DIGEST_SIZE];
    struct timespec start;
    struct timespec end;
    double seconds;
    unsigned int round;

    memset(source, 0x5a, sizeof(source));
    aes128_set_encrypt_key(&aes, key);
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (round = 0; round < ROUNDS; ++round)
        aes128_encrypt(&aes, sizeof(source), destination, source);
    clock_gettime(CLOCK_MONOTONIC, &end);
    seconds = elapsed_seconds(&start, &end);
    printf("NETTLE_BENCH aes128_mb_s=%.2f bytes=%u seconds=%.6f\n",
            (double)(BLOCK_BYTES * ROUNDS) / (1024.0 * 1024.0) / seconds,
            BLOCK_BYTES * ROUNDS, seconds);

    clock_gettime(CLOCK_MONOTONIC, &start);
    for (round = 0; round < ROUNDS; ++round) {
        sha256_init(&sha);
        sha256_update(&sha, sizeof(source), source);
        sha256_digest(&sha, sizeof(digest), digest);
    }
    clock_gettime(CLOCK_MONOTONIC, &end);
    seconds = elapsed_seconds(&start, &end);
    printf("NETTLE_BENCH sha256_mb_s=%.2f bytes=%u seconds=%.6f digest0=%02x\n",
            (double)(BLOCK_BYTES * ROUNDS) / (1024.0 * 1024.0) / seconds,
            BLOCK_BYTES * ROUNDS, seconds, digest[0]);
    return 0;
}
