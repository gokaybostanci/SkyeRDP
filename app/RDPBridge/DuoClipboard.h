#pragma once
#include <freerdp/client/cliprdr.h>

typedef struct DuoClipboard DuoClipboard;
DuoClipboard* duo_clipboard_new(void);
void duo_clipboard_free(DuoClipboard* c);
void duo_clipboard_connect(DuoClipboard* c, CliprdrClientContext* channel);
void duo_clipboard_disconnect(DuoClipboard* c);
// CF_UNICODETEXT, UTF-16LE including its final NUL. No UIKit calls on channel threads.
int duo_clipboard_offer(DuoClipboard* c, const BYTE* bytes, UINT32 length, UINT64 token);
// Text (CF_UNICODETEXT, 13) or a picture (CF_DIB, 8: a BITMAPINFOHEADER and its pixels, as Windows keeps one).
int duo_clipboard_offer_format(DuoClipboard* c, const BYTE* bytes, UINT32 length, UINT32 format, UINT64 token);
void duo_clipboard_pump(DuoClipboard* c);
// Asks for what the PC's clipboard holds once more (the next pump sends the request). 0 when the PC has offered
// nothing the phone can take.
int duo_clipboard_refetch(DuoClipboard* c);
// Caller owns returned memory and releases it with duo_clipboard_release.
BYTE* duo_clipboard_take_remote(DuoClipboard* c, UINT32* length);
// As above, with the item's format (CF_UNICODETEXT or CF_DIB).
BYTE* duo_clipboard_take_remote_format(DuoClipboard* c, UINT32* length, UINT32* format);
void duo_clipboard_release(void* memory);
UINT64 duo_clipboard_take_ack(DuoClipboard* c);
int duo_clipboard_available(DuoClipboard* c);
DuoClipboard* duo_context_clipboard(rdpContext* context);
