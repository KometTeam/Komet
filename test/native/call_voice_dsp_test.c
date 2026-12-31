#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../../ios/Runner/KometCallVoiceDSP.h"

static const double cycle = 6.283185307179586;

static void startRobot(KometCallVoiceDSP *state, uint64_t lease) {
    KometCallVoiceDSPReset(state);
    assert(KometCallVoiceDSPBegin(state, lease));
    assert(KometCallVoiceDSPSelect(state, lease, true));
}

static void testLeaseAndBypass(void) {
    KometCallVoiceDSP state;
    KometCallVoiceDSPReset(&state);
    float samples[] = { -32768, 0, 123, 32767 };
    float expected[4];
    memcpy(expected, samples, sizeof(samples));
    float *planes[] = {samples};
    assert(!KometCallVoiceDSPBegin(&state, 0));
    assert(KometCallVoiceDSPBegin(&state, 1));
    KometCallVoiceDSPProcess(&state, planes, 1, 4, 48000);
    assert(memcmp(samples, expected, sizeof(samples)) == 0);
    assert(KometCallVoiceDSPSelect(&state, 1, true));
    KometCallVoiceDSPProcess(&state, planes, 1, 4, 48000);
    assert(KometCallVoiceDSPBegin(&state, 2));
    assert(!KometCallVoiceDSPSelect(&state, 1, true));
    assert(!KometCallVoiceDSPEnd(&state, 1));
    assert(!KometCallVoiceDSPBegin(&state, 1));
    assert(!KometCallVoiceDSPBegin(&state, 2));
    memcpy(samples, expected, sizeof(samples));
    KometCallVoiceDSPProcess(&state, planes, 1, 4, 48000);
    assert(memcmp(samples, expected, sizeof(samples)) == 0);
    assert(KometCallVoiceDSPSelect(&state, 2, true));
    KometCallVoiceDSPProcess(&state, planes, 1, 4, 48000);
    assert(KometCallVoiceDSPEnd(&state, 2));
    assert(!KometCallVoiceDSPSelect(&state, 2, true));
    assert(!KometCallVoiceDSPBegin(&state, 2));
    memcpy(samples, expected, sizeof(samples));
    KometCallVoiceDSPProcess(&state, planes, 1, 4, 48000);
    assert(memcmp(samples, expected, sizeof(samples)) == 0);
}

static void testSilenceAndLimits(void) {
    KometCallVoiceDSP state;
    startRobot(&state, 1);
    float samples[480] = {0};
    float *planes[] = {samples};
    KometCallVoiceDSPProcess(&state, planes, 1, 480, 48000);
    for (size_t i = 0; i < 480; ++i) {
        assert(samples[i] == 0);
        samples[i] = i % 2 ? -50000.0f : 50000.0f;
    }
    samples[12] = NAN;
    samples[13] = INFINITY;
    KometCallVoiceDSPProcess(&state, planes, 1, 480, 48000);
    for (size_t i = 0; i < 480; ++i) {
        assert(isfinite(samples[i]));
        assert(samples[i] >= -32768 && samples[i] <= 32767);
    }
    assert(samples[12] == 0);
    assert(samples[13] == 0);
}

static void testStereoAndFrameContinuity(void) {
    KometCallVoiceDSP whole, split;
    startRobot(&whole, 1);
    startRobot(&split, 1);
    float left[480], right[480], stepped[480];
    for (size_t i = 0; i < 480; ++i) {
        left[i] = right[i] = stepped[i] = (float)(10000 * sin(cycle * i / 48));
    }
    float *stereo[] = {left, right};
    float *block1[] = {stepped};
    float *block2[] = {stepped + 173};
    KometCallVoiceDSPProcess(&whole, stereo, 2, 480, 48000);
    KometCallVoiceDSPProcess(&split, block1, 1, 173, 48000);
    KometCallVoiceDSPProcess(&split, block2, 1, 307, 48000);
    assert(memcmp(left, right, sizeof(left)) == 0);
    assert(memcmp(left, stepped, sizeof(left)) == 0);
}

static double component(const float *samples, size_t count, double frequency, double rate) {
    double real = 0, imag = 0;
    for (size_t i = 0; i < count; ++i) {
        const double phase = cycle * frequency * i / rate;
        real += samples[i] * cos(phase);
        imag += samples[i] * sin(phase);
    }
    return 2 * hypot(real, imag) / count;
}

static void testRobotAndTransition(double sampleRate) {
    KometCallVoiceDSP state;
    startRobot(&state, 1);
    const size_t frameCount = (size_t)(sampleRate / 20);
    const size_t count = (size_t)(sampleRate / 5);
    float warmup[2400];
    float samples[9600];
    for (size_t i = 0; i < frameCount; ++i) warmup[i] = 10000;
    float *warmupPlanes[] = {warmup};
    KometCallVoiceDSPProcess(&state, warmupPlanes, 1, frameCount, sampleRate);
    assert(warmup[0] == 10000);
    for (size_t i = 1; i < frameCount; ++i) {
        assert(fabs(warmup[i] - warmup[i - 1]) < 1000);
    }
    for (size_t i = 0; i < count; ++i) {
        samples[i] = (float)(10000 * sin(cycle * 1000 * i / sampleRate));
    }
    float *planes[] = {samples};
    KometCallVoiceDSPProcess(&state, planes, 1, count, sampleRate);
    assert(component(samples, count, 925, sampleRate) > 4000);
    assert(component(samples, count, 1075, sampleRate) > 4000);
    assert(component(samples, count, 1000, sampleRate) > 1400);
    assert(component(samples, count, 1000, sampleRate) < 1600);
    assert(KometCallVoiceDSPSelect(&state, 1, false));
    for (size_t i = 0; i < frameCount; ++i) warmup[i] = 10000;
    KometCallVoiceDSPProcess(&state, warmupPlanes, 1, frameCount, sampleRate);
    assert(warmup[frameCount - 1] == 10000);
    assert(state.mix == 0);
    for (size_t i = 0; i < frameCount; ++i) warmup[i] = (float)i;
    KometCallVoiceDSPProcess(&state, warmupPlanes, 1, frameCount, sampleRate);
    for (size_t i = 0; i < frameCount; ++i) assert(warmup[i] == (float)i);
}

int main(void) {
    testLeaseAndBypass();
    testSilenceAndLimits();
    testStereoAndFrameContinuity();
    testRobotAndTransition(8000);
    testRobotAndTransition(16000);
    testRobotAndTransition(32000);
    testRobotAndTransition(48000);
    puts("Call voice DSP: all 7 scenarios passed");
    return 0;
}
