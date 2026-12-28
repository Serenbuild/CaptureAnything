#ifndef SHOT_STITCH_H
#define SHOT_STITCH_H
#include <stdint.h>
#include <stddef.h>

/* Caller supplies tightly packed, top-down BGRA rows. Single writer per session.
   A rejected frame never changes the reference or the output. */
typedef struct SAStitch SAStitch;
SAStitch *sa_new(int width, int height);
int sa_height(const SAStitch *s);
/* Positive = appended rows; 0 = no movement found; -1 = uncertain; -2 = size cap;
   -3 = reverse; -4 = invalid buffer; -5 = out of memory. */
int sa_push(SAStitch *s, const uint8_t *bytes, size_t count);
/* Transfers ownership to the caller. Dispose of the session after taking. */
uint8_t *sa_take(SAStitch *s);
void sa_free(SAStitch *s);
/* Swaps rows and columns: in is w by h, out becomes h by w. Sideways captures are
   turned on their side with it, joined as rows, and turned back. */
void sa_transpose(const uint32_t *in, int w, int h, uint32_t *out);
#endif
