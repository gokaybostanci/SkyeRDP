#pragma once
#include <freerdp/freerdp.h>
#include "DuoClipboard.h"
// Install before freerdp_context_new. All requests are made on the session thread.
void duo_display_install(freerdp* instance);
// 1 when this build of FreeRDP has the graphics pipeline channel (rdpgfx), so it may be offered to the PC.
int duo_gfx_available(void);
// 0: not negotiated yet, 1: sent, -1: rejected/failed (keep the current desktop).
int duo_display_resize(rdpContext* context, UINT32 width, UINT32 height,
                       UINT32 desktopScale, UINT32 deviceScale);
