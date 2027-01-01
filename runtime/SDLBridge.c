/*
 * runtime/SDLBridge.c
 *
 * Compiled directly into our iOS libSDL3.dylib so it can call SDL3's internal
 * event-dispatch functions safely and expose display/layout controls to UIKit.
 */
#include "SDL_internal.h"
#include "events/SDL_keyboard_c.h"
#include "events/SDL_mouse_c.h"

#ifdef SDL_PLATFORM_IOS
extern void FIOSUIKitRequestLayoutUpdate(void);
extern void FIOSUIKitApplyRenderScale(float scale);
extern void FIOSUIKitGetMetalDrawableSize(int *pixW, int *pixH);
#endif

static float g_reserved_bottom = 0.0f;
static float g_corner_margin = 10.0f;
static float g_render_scale = 2.0f; /* 0.0 means native screen scale */

static SDL_Window *fios_input_window(void)
{
    SDL_Window *window = SDL_GetMouseFocus();
    if (!window) {
        window = SDL_GetKeyboardFocus();
    }
    if (!window) {
        int count = 0;
        SDL_Window **windows = SDL_GetWindows(&count);
        if (windows && count > 0) {
            window = windows[0];
        }
        SDL_free(windows);
    }
    return window;
}

SDL_DECLSPEC void SDLCALL FIOSKeyboard(int scancode, int down)
{
    SDL_SendKeyboardKey(0, SDL_GLOBAL_KEYBOARD_ID, 0, (SDL_Scancode)scancode, down != 0);
}

SDL_DECLSPEC void SDLCALL FIOSTextInput(const char *utf8)
{
    if (!utf8 || !utf8[0]) {
        return;
    }
    SDL_Window *window = fios_input_window();
    if (window && SDL_TextInputActive(window)) {
        SDL_SendKeyboardText(utf8);
    } else {
        SDL_SendKeyboardText(utf8);
    }
}

SDL_DECLSPEC int SDLCALL FIOSIsTextInputActive(void)
{
    SDL_Window *window = fios_input_window();
    return (window && SDL_TextInputActive(window)) ? 1 : 0;
}

SDL_DECLSPEC void SDLCALL FIOSMouseButton(int button, int down)
{
    SDL_Window *window = fios_input_window();
    if (!window) {
        return;
    }
    SDL_SendMouseButton(0, window, SDL_GLOBAL_MOUSE_ID, (Uint8)button, down != 0);
}

SDL_DECLSPEC void SDLCALL FIOSMouseMoveAbs(float normX, float normY)
{
    SDL_Window *window = fios_input_window();
    if (!window) {
        return;
    }
    int w = 0, h = 0;
    SDL_GetWindowSize(window, &w, &h);
    if (w <= 0 || h <= 0) {
        return;
    }
    float cx = SDL_clamp(normX, 0.0f, 1.0f);
    float cy = SDL_clamp(normY, 0.0f, 1.0f);
    SDL_SendMouseMotion(0, window, SDL_GLOBAL_MOUSE_ID, false, cx * (float)w, cy * (float)h);
}

SDL_DECLSPEC void SDLCALL FIOSMouseMoveRel(float dx, float dy)
{
    SDL_Window *window = fios_input_window();
    if (!window) {
        return;
    }
    SDL_SendMouseMotion(0, window, SDL_GLOBAL_MOUSE_ID, true, dx, dy);
}

SDL_DECLSPEC void SDLCALL FIOSMouseWheel(float dx, float dy)
{
    SDL_Window *window = fios_input_window();
    if (!window) {
        return;
    }
    SDL_SendMouseWheel(0, window, SDL_GLOBAL_MOUSE_ID, dx, dy, SDL_MOUSEWHEEL_NORMAL);
}

SDL_DECLSPEC int SDLCALL FIOSGetPointer(float *normX, float *normY)
{
    SDL_Window *window = fios_input_window();
    if (!window) {
        return 0;
    }
    int w = 0, h = 0;
    SDL_GetWindowSize(window, &w, &h);
    if (w <= 0 || h <= 0) {
        return 0;
    }
    float mx = 0.0f, my = 0.0f;
    SDL_GetMouseState(&mx, &my);
    if (normX) *normX = mx / (float)w;
    if (normY) *normY = my / (float)h;
    return 1;
}

SDL_DECLSPEC void SDLCALL FIOSSetReservedBottom(float pts)
{
    g_reserved_bottom = pts < 0.0f ? 0.0f : pts;
}

SDL_DECLSPEC float SDLCALL FIOSGetReservedBottom(void)
{
    return g_reserved_bottom;
}

SDL_DECLSPEC void SDLCALL FIOSSetCornerMargin(float pts)
{
    g_corner_margin = pts < 0.0f ? 0.0f : pts;
}

SDL_DECLSPEC float SDLCALL FIOSGetCornerMargin(void)
{
    return g_corner_margin;
}

SDL_DECLSPEC void SDLCALL FIOSSetRenderScale(float scale)
{
    if (scale < 0.0f) {
        scale = 0.0f;
    }
    if (scale > 4.0f) {
        scale = 4.0f;
    }
    g_render_scale = scale;
#ifdef SDL_PLATFORM_IOS
    FIOSUIKitApplyRenderScale(scale);
#endif
}

SDL_DECLSPEC float SDLCALL FIOSGetRenderScale(float nativeScale)
{
    if (g_render_scale <= 0.01f) {
        return nativeScale > 0.0f ? nativeScale : 1.0f;
    }
    if (nativeScale > 0.0f && g_render_scale > nativeScale) {
        return nativeScale;
    }
    return g_render_scale;
}

SDL_DECLSPEC void SDLCALL FIOSRequestLayoutUpdate(void)
{
#ifdef SDL_PLATFORM_IOS
    FIOSUIKitRequestLayoutUpdate();
#endif
}

SDL_DECLSPEC void SDLCALL FIOSGetWindowMetrics(int *winW, int *winH, int *pixW, int *pixH)
{
    SDL_Window *window = fios_input_window();
    int ww = 0, wh = 0, pw = 0, ph = 0;
    if (window) {
        SDL_GetWindowSize(window, &ww, &wh);
        SDL_GetWindowSizeInPixels(window, &pw, &ph);
    }
#ifdef SDL_PLATFORM_IOS
    int mpw = 0, mph = 0;
    FIOSUIKitGetMetalDrawableSize(&mpw, &mph);
    if (mpw > 0 && mph > 0) {
        pw = mpw;
        ph = mph;
    }
#endif
    if (winW) *winW = ww;
    if (winH) *winH = wh;
    if (pixW) *pixW = pw;
    if (pixH) *pixH = ph;
}
