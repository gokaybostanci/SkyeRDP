#include "DuoClipboard.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <winpr/user.h>

#define DUO_CLIP_MAX (2U * 1024U * 1024U)
struct DuoClipboard {
    pthread_mutex_t mutex;
    CliprdrClientContext* channel;
    BOOL ready, awaitingAck, requesting, remoteHasText;
    BYTE *pending, *active, *received;
    UINT32 pendingLength, activeLength, receivedLength;
    UINT64 pendingToken, activeToken, ackToken, remoteVersion, requestedVersion;
};

static UINT request_remote(DuoClipboard* c) {
    if (!c->remoteHasText || c->requesting) return 0;
    CLIPRDR_FORMAT_DATA_REQUEST request = {0};
    request.common.msgType = CB_FORMAT_DATA_REQUEST;
    request.requestedFormatId = CF_UNICODETEXT;
    c->requesting = TRUE;
    c->requestedVersion = c->remoteVersion;
    UINT rc = c->channel->ClientFormatDataRequest(c->channel, &request);
    if (rc) c->requesting = FALSE;
    return rc;
}

static UINT monitor_ready(CliprdrClientContext* channel, const CLIPRDR_MONITOR_READY* unused) {
    (void)unused;
    DuoClipboard* c = channel->custom;
    CLIPRDR_GENERAL_CAPABILITY_SET general = {0};
    general.capabilitySetType = CB_CAPSTYPE_GENERAL;
    general.capabilitySetLength = CB_CAPSTYPE_GENERAL_LEN;
    general.version = CB_CAPS_VERSION_2;
    general.generalFlags = CB_USE_LONG_FORMAT_NAMES; // no file redirection
    CLIPRDR_CAPABILITIES caps = {0};
    caps.common.msgType = CB_CLIP_CAPS;
    caps.cCapabilitiesSets = 1;
    caps.capabilitySets = (CLIPRDR_CAPABILITY_SET*)&general;
    UINT rc = channel->ClientCapabilities(channel, &caps);
    if (rc) return rc;
    pthread_mutex_lock(&c->mutex);
    c->ready = TRUE;
    // Do not publish an empty phone clipboard at connect: preserve the PC's clipboard.
    pthread_mutex_unlock(&c->mutex);
    return 0;
}

static UINT server_caps(CliprdrClientContext* channel, const CLIPRDR_CAPABILITIES* caps) {
    (void)channel; (void)caps; return 0;
}

static UINT server_list(CliprdrClientContext* channel, const CLIPRDR_FORMAT_LIST* list) {
    DuoClipboard* c = channel->custom;
    BOOL text = FALSE;
    for (UINT32 i = 0; list->formats && i < list->numFormats; ++i)
        if (list->formats[i].formatId == CF_UNICODETEXT) text = TRUE;
    CLIPRDR_FORMAT_LIST_RESPONSE response = {0};
    response.common.msgType = CB_FORMAT_LIST_RESPONSE;
    response.common.msgFlags = CB_RESPONSE_OK;
    UINT rc = channel->ClientFormatListResponse(channel, &response);
    if (rc) return rc;
    pthread_mutex_lock(&c->mutex);
    c->remoteVersion++;
    c->remoteHasText = text;
    free(c->received); c->received = NULL; c->receivedLength = 0;
    rc = request_remote(c);
    pthread_mutex_unlock(&c->mutex);
    return rc;
}

static UINT server_data(CliprdrClientContext* channel, const CLIPRDR_FORMAT_DATA_RESPONSE* response) {
    DuoClipboard* c = channel->custom;
    pthread_mutex_lock(&c->mutex);
    if (c->requesting && c->requestedVersion == c->remoteVersion && c->remoteHasText &&
        (response->common.msgFlags & CB_RESPONSE_OK) && response->requestedFormatData &&
        response->common.dataLen >= 2 && response->common.dataLen <= DUO_CLIP_MAX &&
        response->common.dataLen % 2 == 0) {
        BYTE* copy = malloc(response->common.dataLen);
        if (copy) {
            memcpy(copy, response->requestedFormatData, response->common.dataLen);
            free(c->received); c->received = copy;
            c->receivedLength = response->common.dataLen;
        }
    }
    BOOL stale = c->requestedVersion != c->remoteVersion;
    c->requesting = FALSE;
    UINT rc = stale ? request_remote(c) : 0;
    pthread_mutex_unlock(&c->mutex);
    return rc;
}

static UINT server_request(CliprdrClientContext* channel, const CLIPRDR_FORMAT_DATA_REQUEST* request) {
    DuoClipboard* c = channel->custom;
    CLIPRDR_FORMAT_DATA_RESPONSE response = {0};
    response.common.msgType = CB_FORMAT_DATA_RESPONSE;
    response.common.msgFlags = CB_RESPONSE_FAIL;
    pthread_mutex_lock(&c->mutex);
    if (request->requestedFormatId == CF_UNICODETEXT && c->active) {
        response.common.msgFlags = CB_RESPONSE_OK;
        response.common.dataLen = c->activeLength;
        response.requestedFormatData = c->active;
    }
    UINT rc = channel->ClientFormatDataResponse(channel, &response);
    pthread_mutex_unlock(&c->mutex);
    return rc;
}

static UINT server_ack(CliprdrClientContext* channel, const CLIPRDR_FORMAT_LIST_RESPONSE* response) {
    DuoClipboard* c = channel->custom;
    pthread_mutex_lock(&c->mutex);
    if (c->awaitingAck && (response->common.msgFlags & CB_RESPONSE_OK)) c->ackToken = c->activeToken;
    c->awaitingAck = FALSE;
    pthread_mutex_unlock(&c->mutex);
    return 0;
}

DuoClipboard* duo_clipboard_new(void) {
    DuoClipboard* c = calloc(1, sizeof(*c));
    if (c && pthread_mutex_init(&c->mutex, NULL) != 0) { free(c); return NULL; }
    return c;
}

void duo_clipboard_connect(DuoClipboard* c, CliprdrClientContext* channel) {
    if (!c || !channel) return;
    pthread_mutex_lock(&c->mutex);
    c->channel = channel;
    channel->custom = c;
    channel->MonitorReady = monitor_ready;
    channel->ServerCapabilities = server_caps;
    channel->ServerFormatList = server_list;
    channel->ServerFormatListResponse = server_ack;
    channel->ServerFormatDataRequest = server_request;
    channel->ServerFormatDataResponse = server_data;
    pthread_mutex_unlock(&c->mutex);
}

void duo_clipboard_disconnect(DuoClipboard* c) {
    if (!c) return;
    pthread_mutex_lock(&c->mutex);
    c->channel = NULL; c->ready = FALSE; c->requesting = FALSE; c->awaitingAck = FALSE;
    c->remoteHasText = FALSE; c->ackToken = 0;
    free(c->active); c->active = NULL; c->activeLength = 0;
    free(c->pending); c->pending = NULL; c->pendingLength = 0;
    free(c->received); c->received = NULL; c->receivedLength = 0;
    pthread_mutex_unlock(&c->mutex);
}

void duo_clipboard_free(DuoClipboard* c) {
    if (!c) return;
    duo_clipboard_disconnect(c);
    pthread_mutex_destroy(&c->mutex);
    free(c);
}

int duo_clipboard_offer(DuoClipboard* c, const BYTE* bytes, UINT32 length, UINT64 token) {
    if (!c || !bytes || length < 2 || length > DUO_CLIP_MAX || length % 2 ||
        bytes[length - 1] != 0 || bytes[length - 2] != 0) return 0;
    BYTE* copy = malloc(length);
    if (!copy) return 0;
    memcpy(copy, bytes, length);
    pthread_mutex_lock(&c->mutex);
    free(c->pending); c->pending = copy; c->pendingLength = length; c->pendingToken = token;
    pthread_mutex_unlock(&c->mutex);
    return 1;
}

void duo_clipboard_pump(DuoClipboard* c) {
    if (!c) return;
    pthread_mutex_lock(&c->mutex);
    if (c->ready && c->channel && c->pending && !c->awaitingAck) {
        free(c->active); c->active = c->pending; c->activeLength = c->pendingLength;
        c->activeToken = c->pendingToken; c->pending = NULL; c->pendingLength = 0;
        CLIPRDR_FORMAT format = {0}; format.formatId = CF_UNICODETEXT;
        CLIPRDR_FORMAT_LIST list = {0};
        list.common.msgType = CB_FORMAT_LIST; list.numFormats = 1; list.formats = &format;
        c->awaitingAck = TRUE;
        if (c->channel->ClientFormatList(c->channel, &list) != 0) c->awaitingAck = FALSE;
    }
    pthread_mutex_unlock(&c->mutex);
}

BYTE* duo_clipboard_take_remote(DuoClipboard* c, UINT32* length) {
    if (!c || !length) return NULL;
    pthread_mutex_lock(&c->mutex);
    BYTE* data = c->received; *length = c->receivedLength;
    c->received = NULL; c->receivedLength = 0;
    pthread_mutex_unlock(&c->mutex);
    return data;
}
UINT64 duo_clipboard_take_ack(DuoClipboard* c) {
    if (!c) return 0;
    pthread_mutex_lock(&c->mutex);
    UINT64 token = c->ackToken; c->ackToken = 0;
    pthread_mutex_unlock(&c->mutex);
    return token;
}
int duo_clipboard_available(DuoClipboard* c) {
    if (!c) return 0;
    pthread_mutex_lock(&c->mutex);
    int ready = c->ready && c->channel;
    pthread_mutex_unlock(&c->mutex);
    return ready;
}
void duo_clipboard_release(void* memory) { free(memory); }
