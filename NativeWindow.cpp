#include "NativeWindow.h"
#include "RmlUi_Platform_SDL.h"
#include "RmlUi_Renderer_GL3.h"
#include <RmlUi/Core/Core.h>
#include <RmlUi/Core/Context.h>
#include <memory>

namespace {
// Image decoding is deliberately deferred until a safe general-purpose
// decoder is integrated. Generated textures (including fonts) work now.
class WindowRenderer final : public RenderInterface_GL3 {
public:
    Rml::TextureHandle LoadTexture(Rml::Vector2i& size, const Rml::String&) override {
        size = {0, 0};
        return {};
    }
};

SDL_Window* window = nullptr;
SDL_GLContext gl = nullptr;
bool sdl_started = false;
bool gl_loaded = false;
bool running = false;
std::unique_ptr<SystemInterface_SDL> system_interface;
std::unique_ptr<WindowRenderer> renderer;
std::unique_ptr<TextInputMethodEditor_SDL> ime;
}

namespace NativeWindow {
bool Active() { return window && renderer; }

void Close() {
    // RmlUi must have released all geometry and textures first.
    renderer.reset();
    ime.reset();
    system_interface.reset();
    if (gl_loaded) RmlGL3::Shutdown();
    gl_loaded = false;
    if (gl) SDL_GL_DestroyContext(gl);
    gl = nullptr;
    if (window) SDL_DestroyWindow(window);
    window = nullptr;
    if (sdl_started) SDL_QuitSubSystem(SDL_INIT_VIDEO);
    sdl_started = false;
    running = false;
}

bool Open(const char* title, int width, int height, bool resizable, Rml::String& error) {
    auto fail = [&](const char* what) {
        error = Rml::String(what) + ": " + SDL_GetError();
        Close();
        return false;
    };
    if (!SDL_InitSubSystem(SDL_INIT_VIDEO))
        return fail("SDL video initialization failed");
    sdl_started = true;
    SDL_GL_ResetAttributes();
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3) ||
        !SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1))
        return fail("OpenGL attribute setup failed");
#ifdef __APPLE__
    if (!SDL_GL_SetAttribute(SDL_GL_CONTEXT_FLAGS, SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG))
        return fail("OpenGL context flag setup failed");
#endif
    SDL_SetHint(SDL_HINT_IME_IMPLEMENTED_UI, "composition");
    SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0");
    window = SDL_CreateWindow(title, width, height, SDL_WINDOW_OPENGL |
        SDL_WINDOW_HIGH_PIXEL_DENSITY | (resizable ? SDL_WINDOW_RESIZABLE : 0));
    if (!window) return fail("SDL window creation failed");
    gl = SDL_GL_CreateContext(window);
    if (!gl || !SDL_GL_MakeCurrent(window, gl))
        return fail("OpenGL context creation failed");
    SDL_GL_SetSwapInterval(1);
    if (!RmlGL3::Initialize(&error)) {
        Close();
        return false;
    }
    gl_loaded = true;
    renderer.reset(new WindowRenderer);
    if (!*renderer) {
        error = "OpenGL renderer initialization failed";
        Close();
        return false;
    }
    system_interface.reset(new SystemInterface_SDL(window));
    ime.reset(new TextInputMethodEditor_SDL);
    running = true;
    return true;
}

void InstallInterfaces() {
    Rml::SetRenderInterface(renderer.get());
    Rml::SetSystemInterface(system_interface.get());
    Rml::SetTextInputHandler(ime.get());
}
Rml::Vector2i Dimensions() {
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(window, &w, &h);
    return {w, h};
}
float DisplayScale() {
    const float scale = SDL_GetWindowDisplayScale(window);
    return scale > 0 ? scale : 1.f;
}

int Poll(Rml::Context* context, int wait_ms) {
    if (!running) return -1;
    SDL_Event event;
    const bool received = wait_ms > 0 ? SDL_WaitEventTimeout(&event, wait_ms) : SDL_PollEvent(&event);
    if (!received) return 0;
    if (event.type == SDL_EVENT_QUIT ||
        (event.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED &&
         event.window.windowID == SDL_GetWindowID(window))) {
        running = false;
        return -1;
    }
    if (event.type == SDL_EVENT_TEXT_EDITING)
        ime->HandleEdit(event.edit);
    else
        RmlSDL::InputEventHandler(context, window, event);
    return 1;
}

bool Render(Rml::Context* context) {
    if (!SDL_GL_MakeCurrent(window, gl)) return false;
    const auto size = Dimensions();
    if (size.x <= 0 || size.y <= 0) return true;
    renderer->SetViewport(size.x, size.y);
    renderer->Clear();
    renderer->BeginFrame();
    const bool ok = context->Render();
    renderer->EndFrame();
    return SDL_GL_SwapWindow(window) && ok;
}
}
