// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Rodrigo Simoes (macOS 27 port) & Syncr0ndi (AlleyCat-Recomp)
#include "alleycat_bridge.h"

#include "game_file.h"
#include "pc.h"
#include "png_write.h"
#include "v30.h"

extern const v30_entry cat_entries[];
extern const unsigned cat_entry_count;

#include <pthread.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define AC_KEY_QUEUE_CAP 256
#define AC_MEM_SIZE 0x100000u

typedef struct {
    uint8_t scancode;
    bool down;
} ACKeyEvent;

struct ACGameSession {
    PC pc;
    uint8_t *mem;
    uint8_t pix_buf[AC_FRAME_WIDTH * AC_FRAME_HEIGHT];

    void *cb_ctx;
    ACFrameCallback on_frame;
    ACExitCallback on_exit;
    ACFatalCallback on_fatal;

    sigjmp_buf exit_jmp;
    atomic_bool stop_requested;
    atomic_bool sound_enabled;

    pthread_mutex_t input_lock;
    ACKeyEvent key_queue[AC_KEY_QUEUE_CAP];
    int key_head;
    int key_tail;

    bool joy_present;
    uint8_t joy_axis_x;
    uint8_t joy_axis_y;
    uint8_t joy_buttons;

    int exit_code;
    char fatal_report[4096];
};

static _Thread_local ACGameSession *tls_active_session = NULL;

static void bridge_drain_inputs(ACGameSession *s) {
    ACKeyEvent batch[AC_KEY_QUEUE_CAP];
    int count = 0;

    pthread_mutex_lock(&s->input_lock);
    while (s->key_head != s->key_tail && count < AC_KEY_QUEUE_CAP) {
        batch[count++] = s->key_queue[s->key_head];
        s->key_head = (s->key_head + 1) % AC_KEY_QUEUE_CAP;
    }
    bool joy_present = s->joy_present;
    uint8_t jx = s->joy_axis_x;
    uint8_t jy = s->joy_axis_y;
    uint8_t jb = s->joy_buttons;
    pthread_mutex_unlock(&s->input_lock);

    for (int i = 0; i < count; i++) {
        pc_key(&s->pc, batch[i].scancode, batch[i].down);
    }

    s->pc.joy_present = joy_present;
    s->pc.joy_axis[0] = jx;
    s->pc.joy_axis[1] = jy;
    s->pc.joy_buttons = jb;
    s->pc.sound_on = atomic_load_explicit(&s->sound_enabled, memory_order_relaxed);
}

static void bridge_on_frame(PC *p) {
    ACGameSession *s = (ACGameSession *)p->user;
    if (!s) return;

    bridge_drain_inputs(s);

    if (atomic_load_explicit(&s->stop_requested, memory_order_acquire)) {
        p->audio_len = 0;
        siglongjmp(s->exit_jmp, 1);
    }

    pc_render(p, s->pix_buf);

    const uint8_t *ds = p->mem + ((PC_LOAD_SEG + 0x10) << 4);
    uint8_t current_room = ds[4];
    uint8_t special_flag = ds[5];

    bool keep_running = true;
    if (s->on_frame) {
        keep_running = s->on_frame(
            s->cb_ctx,
            s->pix_buf,
            p->audio,
            p->audio_len,
            p->frames,
            current_room,
            special_flag
        );
    }
    p->audio_len = 0;

    if (!keep_running || atomic_load_explicit(&s->stop_requested, memory_order_acquire)) {
        siglongjmp(s->exit_jmp, 1);
    }
}

static void bridge_on_exit(PC *p, int code) {
    ACGameSession *s = (ACGameSession *)p->user;
    if (!s) return;
    s->exit_code = code;
    siglongjmp(s->exit_jmp, 2);
}

static void bridge_on_fatal(const char *report) {
    ACGameSession *s = tls_active_session;
    if (!s) return;
    snprintf(s->fatal_report, sizeof(s->fatal_report), "%s", report ? report : "Unknown CPU fault");
    siglongjmp(s->exit_jmp, 3);
}

ACGameSession *ac_session_create(void) {
    ACGameSession *s = (ACGameSession *)calloc(1, sizeof(ACGameSession));
    if (!s) return NULL;
    s->mem = (uint8_t *)calloc(1, AC_MEM_SIZE);
    if (!s->mem) {
        free(s);
        return NULL;
    }
    pthread_mutex_init(&s->input_lock, NULL);
    atomic_init(&s->stop_requested, false);
    atomic_init(&s->sound_enabled, true);
    s->joy_axis_x = 128;
    s->joy_axis_y = 128;
    return s;
}

void ac_session_destroy(ACGameSession *s) {
    if (!s) return;
    pthread_mutex_destroy(&s->input_lock);
    free(s->mem);
    free(s);
}

int ac_load_game_file(const char *path, uint8_t **out_data, size_t *out_len) {
    return game_file_load(path, out_data, out_len);
}

void ac_free_buffer(uint8_t *buffer) {
    free(buffer);
}

void ac_sha256_hex(const uint8_t *data, size_t len, char out_hex65[65]) {
    sha256_hex(data, len, out_hex65);
}

int ac_write_png_argb(const char *path, const uint32_t *argb, int width, int height, int scale) {
    return png_write_argb(path, argb, width, height, scale);
}

void ac_get_rgbi_palette(uint32_t out_rgb16[16]) {
    if (!out_rgb16) return;
    memcpy(out_rgb16, pc_rgbi_palette, 16 * sizeof(uint32_t));
}

bool ac_session_init(
    ACGameSession *s,
    const uint8_t *exe_data,
    size_t exe_len,
    bool joy_present,
    uint32_t bios_tick_base
) {
    if (!s || !exe_data || exe_len == 0) return false;

    memset(&s->pc, 0, sizeof(s->pc));
    memset(s->mem, 0, AC_MEM_SIZE);
    memset(s->pix_buf, 0, sizeof(s->pix_buf));
    memset(s->fatal_report, 0, sizeof(s->fatal_report));
    s->exit_code = 0;

    pthread_mutex_lock(&s->input_lock);
    s->key_head = 0;
    s->key_tail = 0;
    s->joy_present = joy_present;
    s->joy_axis_x = 128;
    s->joy_axis_y = 128;
    s->joy_buttons = 0;
    pthread_mutex_unlock(&s->input_lock);

    atomic_store_explicit(&s->stop_requested, false, memory_order_release);

    s->pc.mem = s->mem;
    s->pc.user = s;
    s->pc.joy_present = joy_present;
    s->pc.sound_on = atomic_load_explicit(&s->sound_enabled, memory_order_relaxed);
    s->pc.on_frame = bridge_on_frame;
    s->pc.on_exit = bridge_on_exit;

    pc_set_tick_base(bios_tick_base);
    return pc_init(&s->pc, exe_data, exe_len, cat_entries, cat_entry_count);
}

void ac_session_run(
    ACGameSession *s,
    void *ctx,
    ACFrameCallback on_frame,
    ACExitCallback on_exit,
    ACFatalCallback on_fatal
) {
    if (!s) return;

    s->cb_ctx = ctx;
    s->on_frame = on_frame;
    s->on_exit = on_exit;
    s->on_fatal = on_fatal;

    void (*prev_fatal)(const char *) = v30_fatal_hook;
    ACGameSession *prev_tls = tls_active_session;
    tls_active_session = s;
    v30_fatal_hook = bridge_on_fatal;

    int jump_reason = sigsetjmp(s->exit_jmp, 0);
    if (jump_reason == 0) {
        pc_run(&s->pc);
    }

    v30_fatal_hook = prev_fatal;
    tls_active_session = prev_tls;

    if (jump_reason == 2 && s->on_exit) {
        s->on_exit(s->cb_ctx, s->exit_code);
    } else if (jump_reason == 3 && s->on_fatal) {
        s->on_fatal(s->cb_ctx, s->fatal_report);
    }
}

void ac_session_request_stop(ACGameSession *s) {
    if (!s) return;
    atomic_store_explicit(&s->stop_requested, true, memory_order_release);
}

void ac_session_push_key(ACGameSession *s, uint8_t scancode, bool down) {
    if (!s || scancode == 0) return;
    pthread_mutex_lock(&s->input_lock);
    int next_tail = (s->key_tail + 1) % AC_KEY_QUEUE_CAP;
    if (next_tail != s->key_head) {
        s->key_queue[s->key_tail].scancode = scancode;
        s->key_queue[s->key_tail].down = down;
        s->key_tail = next_tail;
    }
    pthread_mutex_unlock(&s->input_lock);
}

void ac_session_set_joystick(ACGameSession *s, bool present, uint8_t axis_x, uint8_t axis_y, uint8_t buttons) {
    if (!s) return;
    pthread_mutex_lock(&s->input_lock);
    s->joy_present = present;
    s->joy_axis_x = axis_x;
    s->joy_axis_y = axis_y;
    s->joy_buttons = buttons;
    pthread_mutex_unlock(&s->input_lock);
}

void ac_session_set_sound_enabled(ACGameSession *s, bool enabled) {
    if (!s) return;
    atomic_store_explicit(&s->sound_enabled, enabled, memory_order_release);
}
