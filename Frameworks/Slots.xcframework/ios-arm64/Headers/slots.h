// The Slot Editor's core (Rust), called from SlotsEngine.swift. See slots/src/calls.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
void slots_start(const char *dir);
void slots_rate(uint32_t rate);
char *slots_fixed(void);
char *slots_state(void);
void slots_free(char *s);
void slots_heard(const uint8_t *m, size_t n);
size_t slots_tick(uint8_t *out, size_t room);
void slots_act(const char *what, int32_t a, int32_t b);
void slots_take(int32_t key, const float *x, size_t n, float rate);
void slots_bring(const char *name, bool kit, int32_t keys);
size_t slots_shape(float *out, size_t room);
float slots_at(void);
bool slots_pull(float *out, size_t n);
void slots_input(uint32_t rate);
void slots_push(const float *x, size_t n);
