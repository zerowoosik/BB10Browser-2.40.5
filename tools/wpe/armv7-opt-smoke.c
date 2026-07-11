#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#if BB10_USE_NEON
#include <arm_neon.h>
#endif

#define WORDS (64U * 1024U)
#define ROUNDS 512U

static uint32_t input_a[WORDS];
static uint32_t input_b[WORDS];
static uint32_t output[WORDS];

static uint64_t now_ns(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
        return 0;
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static __attribute__((noinline)) void scalar_add(void)
{
    unsigned int round;
    size_t i;
    for (round = 0; round < ROUNDS; ++round) {
        for (i = 0; i < WORDS; ++i)
            output[i] = input_a[i] + input_b[i] + round;
    }
}

#if BB10_USE_NEON
static __attribute__((noinline)) void neon_add(void)
{
    unsigned int round;
    size_t i;
    for (round = 0; round < ROUNDS; ++round) {
        uint32x4_t round_v = vdupq_n_u32(round);
        for (i = 0; i < WORDS; i += 4) {
            uint32x4_t a = vld1q_u32(input_a + i);
            uint32x4_t b = vld1q_u32(input_b + i);
            vst1q_u32(output + i, vaddq_u32(vaddq_u32(a, b), round_v));
        }
    }
}
#endif

static uint64_t checksum(void)
{
    uint64_t sum = 0;
    size_t i;
    for (i = 0; i < WORDS; ++i)
        sum += output[i];
    return sum;
}

int main(void)
{
    uint64_t started;
    uint64_t scalar_ns;
    uint64_t scalar_sum;
    uint64_t optimized_ns = 0;
    uint64_t optimized_sum = 0;
    size_t i;

    for (i = 0; i < WORDS; ++i) {
        input_a[i] = (uint32_t)(i * 17U + 3U);
        input_b[i] = (uint32_t)(i * 29U + 11U);
    }

    started = now_ns();
    scalar_add();
    scalar_ns = now_ns() - started;
    scalar_sum = checksum();

#if BB10_USE_NEON
    started = now_ns();
    neon_add();
    optimized_ns = now_ns() - started;
    optimized_sum = checksum();
    if (optimized_sum != scalar_sum) {
        fprintf(stderr, "ARMV7_OPT_SMOKE_FAIL scalar=%llu neon=%llu\n",
                (unsigned long long)scalar_sum,
                (unsigned long long)optimized_sum);
        return 2;
    }
#else
    optimized_sum = scalar_sum;
#endif

    printf("ARMV7_OPT_SMOKE_OK neon=%d scalar_ns=%llu optimized_ns=%llu checksum=%llu\n",
            BB10_USE_NEON ? 1 : 0,
            (unsigned long long)scalar_ns,
            (unsigned long long)optimized_ns,
            (unsigned long long)optimized_sum);
    return 0;
}
