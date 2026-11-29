# RmlUi

Native C++ XS bindings for the RmlUi user interface library.

This is the first development checkpoint of RmlUi 0.01. It provides a headless runtime, contexts, documents, DOM lookup and mutation, and borrowed-object lifetime checks. No window system, graphics backend, or event loop is required. Perl event listeners, copied event snapshots, and safe callback exception propagation are included. Font loading, explicit input processing and layout inspection are available. DOM construction and event propagation controls are available. Application-defined rendering backends are supported through the basic and advanced renderer contract; see RmlUi::Renderer. Optional host system services are supported; see RmlUi::System. Window creation and presentation remain the application's responsibility.

## Build and test

Install Alien::RmlUi 0.02 (and its Alien::FreeType dependency), then run:

```sh
perl Makefile.PL
make
make test
```

A C++17 compiler is required. Set CXX to select a compatible compiler. See the RmlUi POD for the API and current limitations.

MIT license.

## Native desktop window (experimental)

The bundled SDL3/OpenGL 3.3 backend uses Alien::SDL3::Native and upstream RmlUi 6.3 renderer and platform sources (see LICENSE.RmlUi-backends). Run `perl -Mblib examples/window.pl /path/to/font.ttf 'Font Family'` after building. Run `RMLUI_TEST_WINDOW=1 make test` on a graphical desktop for the native smoke test. One window/context, generated textures and fonts only; external image decoding is not yet available. `initialize()` remains headless or accepts custom interfaces; `open_window()` selects the bundled backend. Call from the main application thread.
