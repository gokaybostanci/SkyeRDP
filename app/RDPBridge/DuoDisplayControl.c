#include "DuoDisplayControl.h"
#include <freerdp/client/disp.h>
#include <freerdp/client/rdpgfx.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/gdi/gfx.h>
#include <freerdp/addin.h>
#include <freerdp/client/channels.h>
#include <freerdp/client/cmdline.h>
#include <freerdp/event.h>
#include <pthread.h>
#include <string.h>
#include <winpr/sysinfo.h>

typedef struct {
    rdpContext base;
    pthread_mutex_t mutex;
    DispClientContext* display;
    UINT64 maxArea;
    UINT64 readyAfter;
    BOOL ready;
    BOOL mutexReady;
    DuoClipboard* clipboard;
} DuoContext;

static UINT caps(DispClientContext* display, UINT32 monitors, UINT32 a, UINT32 b) {
    DuoContext* c = display->custom;
    pthread_mutex_lock(&c->mutex);
    c->maxArea = (UINT64)a * b;
    c->ready = monitors > 0 && c->maxArea > 0;
    // Windows can ignore a layout sent immediately after the capabilities PDU.
    c->readyAfter = GetTickCount64() + 500;
    pthread_mutex_unlock(&c->mutex);
    return 0;
}

static void connected(void* context, const ChannelConnectedEventArgs* e) {
    if (strcmp(e->name, CLIPRDR_SVC_CHANNEL_NAME) == 0) {
        duo_clipboard_connect(((DuoContext*)context)->clipboard, e->pInterface);
        return;
    }
    // The graphics pipeline (what Windows' own client uses): FreeRDP's GDI decodes it into the same picture
    // buffer, and EndPaint is called as before.
    if (strcmp(e->name, RDPGFX_DVC_CHANNEL_NAME) == 0) {
        rdpContext* base = context;
        if (base->gdi && e->pInterface) gdi_graphics_pipeline_init(base->gdi, (RdpgfxClientContext*)e->pInterface);
        return;
    }
    if (strcmp(e->name, DISP_DVC_CHANNEL_NAME) != 0 || !e->pInterface) return;
    DuoContext* c = context;
    pthread_mutex_lock(&c->mutex);
    c->display = e->pInterface;
    c->display->custom = c;
    c->display->DisplayControlCaps = caps;
    pthread_mutex_unlock(&c->mutex);
}

static void disconnected(void* context, const ChannelDisconnectedEventArgs* e) {
    if (strcmp(e->name, CLIPRDR_SVC_CHANNEL_NAME) == 0) {
        duo_clipboard_disconnect(((DuoContext*)context)->clipboard);
        return;
    }
    if (strcmp(e->name, RDPGFX_DVC_CHANNEL_NAME) == 0) {
        rdpContext* base = context;
        if (base->gdi && e->pInterface) gdi_graphics_pipeline_uninit(base->gdi, (RdpgfxClientContext*)e->pInterface);
        return;
    }
    if (strcmp(e->name, DISP_DVC_CHANNEL_NAME) != 0) return;
    DuoContext* c = context;
    pthread_mutex_lock(&c->mutex);
    c->display = NULL;
    c->ready = FALSE;
    pthread_mutex_unlock(&c->mutex);
}

static BOOL context_new(freerdp* instance, rdpContext* context) {
    (void)instance;
    DuoContext* c = (DuoContext*)context;
    c->mutexReady = pthread_mutex_init(&c->mutex, NULL) == 0;
    c->clipboard = duo_clipboard_new();
    return c->mutexReady && c->clipboard != NULL;
}

static void context_free(freerdp* instance, rdpContext* context) {
    (void)instance;
    if (context->pubSub) {
        PubSub_UnsubscribeChannelConnected(context->pubSub, connected);
        PubSub_UnsubscribeChannelDisconnected(context->pubSub, disconnected);
    }
    if (((DuoContext*)context)->mutexReady) pthread_mutex_destroy(&((DuoContext*)context)->mutex);
    duo_clipboard_free(((DuoContext*)context)->clipboard);
}

int duo_gfx_available(void) {
    return freerdp_channels_load_static_addin_entry(RDPGFX_CHANNEL_NAME, NULL, NULL,
                                                    FREERDP_ADDIN_CHANNEL_DYNAMIC) != NULL;
}

DuoClipboard* duo_context_clipboard(rdpContext* context) {
    return context ? ((DuoContext*)context)->clipboard : NULL;
}

static pthread_once_t providerOnce = PTHREAD_ONCE_INIT;
static int providerStatus = -1;
static void register_provider(void) {
    providerStatus = freerdp_register_addin_provider(freerdp_channels_load_static_addin_entry, 0);
}

static BOOL pre_connect(freerdp* instance) {
    rdpContext* c = instance->context;
    pthread_once(&providerOnce, register_provider);
    if (providerStatus != 0) return FALSE;
    if (PubSub_SubscribeChannelConnected(c->pubSub, connected) < 0) return FALSE;
    if (PubSub_SubscribeChannelDisconnected(c->pubSub, disconnected) < 0) return FALSE;
    return TRUE;
}

// FreeRDP 3 makes the channel list anew after PreConnect and fills it only here: channels loaded in PreConnect are
// thrown away, and then neither the clipboard nor display control (live resizing) ever opens.
static BOOL load_channels(freerdp* instance) {
    rdpContext* c = instance->context;
    return freerdp_client_load_addins(c->channels, c->settings);
}

void duo_display_install(freerdp* instance) {
    instance->ContextSize = sizeof(DuoContext);
    instance->ContextNew = context_new;
    instance->ContextFree = context_free;
    instance->PreConnect = pre_connect;
    instance->LoadChannels = load_channels;
}

int duo_display_resize(rdpContext* context, UINT32 width, UINT32 height,
                       UINT32 desktopScale, UINT32 deviceScale) {
    DuoContext* c = (DuoContext*)context;
    pthread_mutex_lock(&c->mutex);
    int result = 0;
    if (c->ready && c->display && GetTickCount64() >= c->readyAfter) {
        result = -1;
        if (width >= 200 && height >= 200 && width <= 8192 && height <= 8192 &&
            width % 2 == 0 && (UINT64)width * height <= c->maxArea &&
            c->display->SendMonitorLayout) {
            DISPLAY_CONTROL_MONITOR_LAYOUT m = {0};
            m.Flags = DISPLAY_CONTROL_MONITOR_PRIMARY;
            m.Width = width;
            m.Height = height;
            m.DesktopScaleFactor = desktopScale;
            m.DeviceScaleFactor = deviceScale;
            result = c->display->SendMonitorLayout(c->display, 1, &m) == 0 ? 1 : -1;
        }
    }
    pthread_mutex_unlock(&c->mutex);
    return result;
}
