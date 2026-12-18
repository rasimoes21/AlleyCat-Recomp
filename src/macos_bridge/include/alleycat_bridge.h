// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port) & Syncr0ndi (AlleyCat-Recomp)
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    AC_GAME_FILE_OK = 0,
    AC_GAME_FILE_MISSING = 1,
    AC_GAME_FILE_WRONG = 2
};

enum {
    AC_FRAME_WIDTH = 320,
    AC_FRAME_HEIGHT = 200,
    AC_AUDIO_SAMPLE_RATE = 44100
};

typedef struct ACGameSession ACGameSession;

typedef bool (*ACFrameCallback)(
    void *ctx,
    const uint8_t *indexed320x200,
    const int16_t *audioSamples,
    int audioSampleCount,
    uint64_t frameNumber,
    uint8_t currentRoom,
    uint8_t specialRoomFlag
);

typedef void (*ACExitCallback)(void *ctx, int exitCode);
typedef void (*ACFatalCallback)(void *ctx, const char *report);

ACGameSession *ac_session_create(void);
void ac_session_destroy(ACGameSession *session);

int ac_load_game_file(const char *path, uint8_t **out_data, size_t *out_len);
void ac_free_buffer(uint8_t *buffer);
void ac_sha256_hex(const uint8_t *data, size_t len, char out_hex65[65]);
int ac_write_png_argb(const char *path, const uint32_t *argb, int width, int height, int scale);
void ac_get_rgbi_palette(uint32_t out_rgb16[16]);

bool ac_session_init(
    ACGameSession *session,
    const uint8_t *exe_data,
    size_t exe_len,
    bool joy_present,
    uint32_t bios_tick_base
);

void ac_session_run(
    ACGameSession *session,
    void *ctx,
    ACFrameCallback on_frame,
    ACExitCallback on_exit,
    ACFatalCallback on_fatal
);

void ac_session_request_stop(ACGameSession *session);
void ac_session_push_key(ACGameSession *session, uint8_t scancode, bool down);
void ac_session_set_joystick(ACGameSession *session, bool present, uint8_t axis_x, uint8_t axis_y, uint8_t buttons);
void ac_session_set_sound_enabled(ACGameSession *session, bool enabled);

#ifdef __cplusplus
}
#endif
