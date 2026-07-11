#ifndef BB10BROWSER_HANGUL_H_
#define BB10BROWSER_HANGUL_H_

#include <stdint.h>

typedef uint16_t hangul_char_t;

void hangul_toggle(void);
int hangul_enabled(void);
int hangul_has_preedit(void);
int hangul_get_preedit(hangul_char_t *out, int out_cap);
int hangul_flush(hangul_char_t *out, int out_cap);
int hangul_process_key(int key, int modifiers, hangul_char_t *out, int out_cap,
        int *consumed);

#endif /* BB10BROWSER_HANGUL_H_ */
