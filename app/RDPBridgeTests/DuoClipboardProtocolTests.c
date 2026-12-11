#include "../RDPBridge/DuoClipboard.h"
#include <winpr/user.h>
#include <string.h>

typedef struct { UINT formats, requests, imageRequests, flags, length; BYTE data[64]; } Recorded;
static UINT capabilities(CliprdrClientContext* c, const CLIPRDR_CAPABILITIES* v) {
    ((Recorded*)c->handle)->flags = ((CLIPRDR_GENERAL_CAPABILITY_SET*)v->capabilitySets)->generalFlags;
    return 0;
}
static UINT formats(CliprdrClientContext* c, const CLIPRDR_FORMAT_LIST* v) {
    ((Recorded*)c->handle)->formats = v->numFormats == 1 ? v->formats[0].formatId : 0;
    return 0;
}
static UINT request(CliprdrClientContext* c, const CLIPRDR_FORMAT_DATA_REQUEST* v) {
    if (v->requestedFormatId == CF_UNICODETEXT) ((Recorded*)c->handle)->requests++;
    if (v->requestedFormatId == CF_DIB) ((Recorded*)c->handle)->imageRequests++;
    return 0;
}
static UINT ack(CliprdrClientContext* c, const CLIPRDR_FORMAT_LIST_RESPONSE* v) { (void)c; (void)v; return 0; }
static UINT data(CliprdrClientContext* c, const CLIPRDR_FORMAT_DATA_RESPONSE* v) {
    Recorded* r = c->handle;
    r->flags = v->common.msgFlags; r->length = v->common.dataLen;
    if (r->length <= sizeof(r->data) && v->requestedFormatData) memcpy(r->data, v->requestedFormatData, r->length);
    return 0;
}

// Calls the real channel handlers with a recording transport; no server or user clipboard is involved.
int duo_clipboard_protocol_checks(void) {
    int failures = 0;
    Recorded r = {0};
    CliprdrClientContext channel = {0};
    channel.handle = &r;
    channel.ClientCapabilities = capabilities; channel.ClientFormatList = formats;
    channel.ClientFormatDataRequest = request; channel.ClientFormatDataResponse = data;
    channel.ClientFormatListResponse = ack;
    DuoClipboard* c = duo_clipboard_new();
    if (!c) return -1;
    duo_clipboard_connect(c, &channel);
    CLIPRDR_MONITOR_READY ready = {0};
    channel.MonitorReady(&channel, &ready);
    if (!duo_clipboard_available(c) || r.flags != CB_USE_LONG_FORMAT_NAMES) failures |= 1;
    const BYTE unicode[] = {0x1f, 0x01, 0x31, 0x01, 0x3d, 0xd8, 0x00, 0xde, 0, 0}; // ğ, ı, emoji
    if (!duo_clipboard_offer(c, unicode, sizeof(unicode), 7)) failures |= 2;
    duo_clipboard_pump(c);
    if (r.formats != CF_UNICODETEXT) failures |= 4;
    CLIPRDR_FORMAT_DATA_REQUEST read = {0}; read.requestedFormatId = CF_UNICODETEXT;
    channel.ServerFormatDataRequest(&channel, &read);
    if (r.flags != CB_RESPONSE_OK || r.length != sizeof(unicode) || memcmp(r.data, unicode, sizeof(unicode))) failures |= 8;
    CLIPRDR_FORMAT_LIST_RESPONSE accepted = {0}; accepted.common.msgFlags = CB_RESPONSE_OK;
    channel.ServerFormatListResponse(&channel, &accepted);
    if (duo_clipboard_take_ack(c) != 7 || duo_clipboard_take_ack(c) != 0) failures |= 16;

    CLIPRDR_FORMAT format = {0}; format.formatId = CF_UNICODETEXT;
    CLIPRDR_FORMAT_LIST list = {0}; list.numFormats = 1; list.formats = &format;
    channel.ServerFormatList(&channel, &list);
    channel.ServerFormatList(&channel, &list); // a newer copy while the previous read is in flight
    CLIPRDR_FORMAT_DATA_RESPONSE response = {0};
    response.common.msgFlags = CB_RESPONSE_OK; response.common.dataLen = sizeof(unicode);
    response.requestedFormatData = unicode;
    channel.ServerFormatDataResponse(&channel, &response);
    UINT32 length = 0;
    BYTE* received = duo_clipboard_take_remote(c, &length);
    if (received || r.requests != 2) failures |= 32;
    duo_clipboard_release(received);
    channel.ServerFormatDataResponse(&channel, &response);
    received = duo_clipboard_take_remote(c, &length);
    if (!received || length != sizeof(unicode) || memcmp(received, unicode, sizeof(unicode))) failures |= 64;
    duo_clipboard_release(received);

    channel.ServerFormatList(&channel, &list);
    response.common.dataLen = 3; // malformed UTF-16 must not reach UIKit
    channel.ServerFormatDataResponse(&channel, &response);
    received = duo_clipboard_take_remote(c, &length);
    if (received || duo_clipboard_offer(c, unicode, 3, 8)) failures |= 128;
    duo_clipboard_release(received);

    // A picture both ways: offered as CF_DIB and given when Windows asks; the PC's CF_DIB taken with its format.
    BYTE dib[44] = {40, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 32, 0}; // 1 x 1, 32 bits, then one pixel
    dib[40] = 0x10; dib[41] = 0x20; dib[42] = 0x30;
    if (!duo_clipboard_offer_format(c, dib, sizeof(dib), CF_DIB, 9)) failures |= 512;
    if (duo_clipboard_offer_format(c, dib, 20, CF_DIB, 10)) failures |= 512; // shorter than its header
    duo_clipboard_pump(c);
    if (r.formats != CF_DIB) failures |= 1024;
    read.requestedFormatId = CF_DIB;
    channel.ServerFormatDataRequest(&channel, &read);
    if (r.flags != CB_RESPONSE_OK || r.length != sizeof(dib) || memcmp(r.data, dib, sizeof(dib))) failures |= 1024;
    channel.ServerFormatListResponse(&channel, &accepted);
    if (duo_clipboard_take_ack(c) != 9) failures |= 1024;
    CLIPRDR_FORMAT both[2] = {{0}, {0}};
    both[0].formatId = CF_DIB;
    list.numFormats = 1; list.formats = both;
    channel.ServerFormatList(&channel, &list);
    if (r.imageRequests != 0) failures |= 2048; // a picture is not fetched until asked for
    if (!duo_clipboard_refetch(c)) failures |= 2048;
    duo_clipboard_pump(c);
    if (r.imageRequests != 1) failures |= 2048;
    response.common.dataLen = sizeof(dib); response.requestedFormatData = dib;
    channel.ServerFormatDataResponse(&channel, &response);
    UINT32 kind = 0;
    received = duo_clipboard_take_remote_format(c, &length, &kind);
    if (!received || kind != CF_DIB || length != sizeof(dib)) failures |= 2048;
    duo_clipboard_release(received);
    // Text and a picture together (a spreadsheet's cells): the text is taken.
    both[1].formatId = CF_UNICODETEXT; list.numFormats = 2;
    UINT before = r.requests;
    channel.ServerFormatList(&channel, &list);
    if (r.requests != before + 1) failures |= 4096;
    // Asked for again by the person (the Copy from PC button): one more request, on the next pump.
    channel.ServerFormatDataResponse(&channel, &response);
    if (!duo_clipboard_refetch(c)) failures |= 8192;
    duo_clipboard_pump(c);
    if (r.requests != before + 2) failures |= 8192;
    duo_clipboard_disconnect(c);
    if (duo_clipboard_available(c) || duo_clipboard_take_ack(c)) failures |= 256;
    duo_clipboard_free(c);
    return failures;
}
