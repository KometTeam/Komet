#ifndef KOMET_CALL_VOICE_DSP_H
#define KOMET_CALL_VOICE_DSP_H

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    double phase;
    float mix;
    bool enabled;
    uint64_t latestLease;
    uint64_t activeLease;
} KometCallVoiceDSP;

static inline void KometCallVoiceDSPReset(KometCallVoiceDSP *state) {
    *state = (KometCallVoiceDSP){0};
}

static inline void KometCallVoiceDSPResetSignal(KometCallVoiceDSP *state) {
    state->phase = 0;
    state->mix = 0;
}

static inline bool KometCallVoiceDSPBegin(KometCallVoiceDSP *state, uint64_t lease) {
    if (lease <= state->latestLease) return false;
    state->latestLease = lease;
    state->activeLease = lease;
    state->enabled = false;
    KometCallVoiceDSPResetSignal(state);
    return true;
}

static inline bool KometCallVoiceDSPSelect(KometCallVoiceDSP *state, uint64_t lease,
                                           bool robot) {
    if (lease == 0 || state->activeLease != lease) return false;
    state->enabled = robot;
    return true;
}

static inline bool KometCallVoiceDSPEnd(KometCallVoiceDSP *state, uint64_t lease) {
    if (lease == 0 || state->activeLease != lease) return false;
    state->activeLease = 0;
    state->enabled = false;
    KometCallVoiceDSPResetSignal(state);
    return true;
}

static inline void KometCallVoiceDSPProcess(KometCallVoiceDSP *state,
                                            float *const *planes,
                                            size_t channels, size_t frames,
                                            double sampleRate) {
    if (state->activeLease == 0 || !isfinite(sampleRate) || sampleRate < 8000 || channels == 0 ||
        (!state->enabled && state->mix == 0)) {
        return;
    }
    const double cycle = 6.283185307179586;
    const double phaseStep = cycle * 75.0 / sampleRate;
    const float mixStep = (float)(0.85 / (0.005 * sampleRate));
    const float target = state->enabled ? 0.85f : 0.0f;

    for (size_t frame = 0; frame < frames; ++frame) {
        if (state->mix < target) {
            state->mix = fminf(target, state->mix + mixStep);
        } else if (state->mix > target) {
            state->mix = fmaxf(target, state->mix - mixStep);
        }
        if (state->mix == 0 && !state->enabled) {
            state->phase = 0;
            break;
        }
        const float gain = 1.0f - state->mix +
                           state->mix * (float)cos(state->phase);
        for (size_t channel = 0; channel < channels; ++channel) {
            const float sample = planes[channel][frame];
            planes[channel][frame] = isfinite(sample)
                ? fmaxf(-32768.0f, fminf(32767.0f, sample * gain))
                : 0.0f;
        }
        state->phase += phaseStep;
        if (state->phase >= cycle) {
            state->phase -= cycle;
        }
    }
}

#endif
