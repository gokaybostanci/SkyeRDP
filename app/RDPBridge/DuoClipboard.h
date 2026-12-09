#pragma once
#include <freerdp/client/cliprdr.h>

typedef struct DuoClipboard DuoClipboard;
DuoClipboard* duo_clipboard_new(void);
void duo_clipboard_free(DuoClipboard* c);
void duo_clipboard_connect(DuoClipboard* c, CliprdrClientContext* channel);
void duo_clipboard_disconnect(DuoClipboard* c);
// CF_UNICODETEXT, UTF-16LE including its final NUL. No UIKit calls on channel threads.
int duo_clipboard_offer(DuoClipboard* c, const BYTE* bytes, UINT32 length, UINT64 token);
void duo_clipboard_pump(DuoClipboard* c);
// Caller owns returned memory and releases it with duo_clipboard_release.
BYTE* duo_clipboard_take_remote(DuoClipboard* c, UINT32* length);
void duo_clipboard_release(void* memory);
UINT64 duo_clipboard_take_ack(DuoClipboard* c);
int duo_clipboard_available(DuoClipboard* c);
DuoClipboard* duo_context_clipboard(rdpContext* context);
