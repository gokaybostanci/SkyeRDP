#pragma once
#include <freerdp/freerdp.h>
#include "DuoClipboard.h"
// Install before freerdp_context_new. All requests are made on the session thread.
void duo_display_install(freerdp* instance);
// 0: not negotiated yet, 1: sent, -1: rejected/failed (keep the current desktop).
int duo_display_resize(rdpContext* context, UINT32 width, UINT32 height,
                       UINT32 desktopScale, UINT32 deviceScale);
