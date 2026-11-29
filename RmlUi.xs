#include <RmlUi/Core.h>
#include <RmlUi/Core/ObserverPtr.h>
#include <unordered_map>
#include <thread>
#include <utility>

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

namespace {

// Native rendering resources are represented by dummy handles only.
// No window system, GPU, or event loop is required.
class HeadlessRenderer final : public Rml::RenderInterface {
public:
    Rml::CompiledGeometryHandle CompileGeometry(Rml::Span<const Rml::Vertex>,
        Rml::Span<const int>) override { return 1; }
    void RenderGeometry(Rml::CompiledGeometryHandle, Rml::Vector2f,
        Rml::TextureHandle) override {}
    void ReleaseGeometry(Rml::CompiledGeometryHandle) override {}
    Rml::TextureHandle LoadTexture(Rml::Vector2i& size,
        const Rml::String&) override { size = {0, 0}; return 0; }
    Rml::TextureHandle GenerateTexture(Rml::Span<const Rml::byte>,
        Rml::Vector2i) override { return 1; }
    void ReleaseTexture(Rml::TextureHandle) override {}
    void EnableScissorRegion(bool) override {}
    void SetScissorRegion(Rml::Rectanglei) override {}
};

enum class Kind { Context, Document, Element };

struct Handle {
    Kind kind;
    Rml::String context;
    UV generation;
    Rml::ObserverPtr<Rml::Element> element;
};

static HeadlessRenderer renderer;
static bool initialized = false;
static std::thread::id owner_thread;
#ifdef MULTIPLICITY
static PerlInterpreter* owner_interp = nullptr;
#endif
static UV serial = 0;
static std::unordered_map<Rml::String, UV> contexts;
static std::unordered_map<UV, Handle> handles;

static bool owns_runtime(pTHX) {
    return initialized && owner_thread == std::this_thread::get_id()
#ifdef MULTIPLICITY
        && owner_interp == aTHX
#endif
        ;
}

static void require_runtime(pTHX) {
    if (!owns_runtime(aTHX))
        croak("RmlUi is not initialized in this interpreter");
}

static Rml::String text_string(pTHX_ SV* value) {
    STRLEN size;
    const char* data = SvPVutf8(value, size);
    return Rml::String(data, size);
}

static Rml::String path_string(pTHX_ SV* value) {
    STRLEN size;
    const char* data = SvPV(value, size);
    return Rml::String(data, size);
}

static SV* text_sv(pTHX_ const Rml::String& value) {
    SV* result = newSVpvn(value.data(), value.size());
    if (is_utf8_string(reinterpret_cast<const U8*>(value.data()), value.size()))
        SvUTF8_on(result);
    return result;
}

// Perl objects contain only monotonically allocated IDs, not C++ addresses.
static UV handle_id(pTHX_ SV* self) {
    if (!SvROK(self) || !sv_derived_from(self, "RmlUi::_Handle"))
        return 0;
    SV* inner = SvRV(self);
    return SvIOK(inner) ? SvUV(inner) : 0;
}

static SV* wrap(pTHX_ Handle handle, const char* package) {
    const UV id = ++serial;
    handles.emplace(id, std::move(handle));
    SV* object = newSV(0);
    sv_setref_uv(object, package, id);
    SvREADONLY_on(SvRV(object));
    return object;
}

static Handle* find_handle(pTHX_ SV* self) {
    if (!owns_runtime(aTHX))
        return nullptr;
    auto it = handles.find(handle_id(aTHX_ self));
    if (it == handles.end())
        return nullptr;
    Handle& h = it->second;
    auto ctx = contexts.find(h.context);
    if (ctx == contexts.end() || ctx->second != h.generation)
        return nullptr;
    if (h.kind != Kind::Context) {
        Rml::Element* e = h.element.get();
        if (!e)
            return nullptr;
        Rml::ElementDocument* doc = h.kind == Kind::Document
            ? static_cast<Rml::ElementDocument*>(e) : e->GetOwnerDocument();
        // UnloadDocument detaches the document before deferred destruction.
        if (!doc || !doc->GetParentNode())
            return nullptr;
    }
    return &h;
}

static Handle* checked(pTHX_ SV* self, Kind kind) {
    Handle* h = find_handle(aTHX_ self);
    if (!h || (h->kind != kind &&
        !(kind == Kind::Element && h->kind == Kind::Document)))
        croak("Invalid or expired RmlUi handle");
    return h;
}

static Rml::Context* checked_context(pTHX_ SV* self) {
    return Rml::GetContext(checked(aTHX_ self, Kind::Context)->context);
}
static Rml::Element* element(pTHX_ SV* self) {
    return checked(aTHX_ self, Kind::Element)->element.get();
}
static Rml::ElementDocument* document(pTHX_ SV* self) {
    return static_cast<Rml::ElementDocument*>(
        checked(aTHX_ self, Kind::Document)->element.get());
}

static SV* wrap_element(pTHX_ SV* source, Rml::Element* e, Kind kind) {
    if (!e)
        return newSV(0);
    Handle* h = find_handle(aTHX_ source);
    return wrap(aTHX_ Handle{kind, h->context, h->generation, e->GetObserverPtr()},
        kind == Kind::Document ? "RmlUi::Document" : "RmlUi::Element");
}

static void shutdown_runtime() {
    // Drop all observer references before RmlUi shuts down its pools.
    handles.clear();
    contexts.clear();
    Rml::Shutdown();
    initialized = false;
#ifdef MULTIPLICITY
    owner_interp = nullptr;
#endif
}

static void validate_dimensions(pTHX_ int width, int height) {
    if (width <= 0 || height <= 0)
        croak("RmlUi context dimensions must be positive");
}

} // namespace

MODULE = RmlUi PACKAGE = RmlUi

PROTOTYPES: DISABLE

SV *
version()
    CODE:
        RETVAL = text_sv(aTHX_ Rml::GetVersion());
    OUTPUT:
        RETVAL

bool
initialize()
    CODE:
        if (initialized) {
            require_runtime(aTHX);
            RETVAL = true;
        } else {
            Rml::SetRenderInterface(&renderer);
            RETVAL = Rml::Initialise();
            if (RETVAL) {
                initialized = true;
                owner_thread = std::this_thread::get_id();
#ifdef MULTIPLICITY
                owner_interp = aTHX;
#endif
            }
        }
    OUTPUT:
        RETVAL

bool
is_initialized()
    CODE:
        RETVAL = owns_runtime(aTHX);
    OUTPUT:
        RETVAL

void
shutdown()
    CODE:
        if (initialized) {
            require_runtime(aTHX);
            shutdown_runtime();
        }

void
_shutdown_at_end()
    CODE:
        if (owns_runtime(aTHX))
            shutdown_runtime();

SV *
create_context(name, width, height)
    SV* name
    int width
    int height
    CODE:
        require_runtime(aTHX);
        validate_dimensions(aTHX_ width, height);
        {
            auto n = text_string(aTHX_ name);
            if (n.empty() || contexts.count(n) || !Rml::CreateContext(n, {width, height})) {
                RETVAL = newSV(0);
            } else {
                const UV generation = ++serial;
                contexts.emplace(n, generation);
                RETVAL = wrap(aTHX_ Handle{Kind::Context, n, generation, {}}, "RmlUi::Context");
            }
        }
    OUTPUT:
        RETVAL

MODULE = RmlUi PACKAGE = RmlUi::_Handle

bool
is_valid(self)
    SV* self
    CODE:
        RETVAL = find_handle(aTHX_ self) != nullptr;
    OUTPUT:
        RETVAL

void
DESTROY(self)
    SV* self
    CODE:
        if (owns_runtime(aTHX))
            handles.erase(handle_id(aTHX_ self));

MODULE = RmlUi PACKAGE = RmlUi::Context

SV *
name(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ checked_context(aTHX_ self)->GetName());
    OUTPUT:
        RETVAL

void
dimensions(self)
    SV* self
    PPCODE:
        {
            auto size = checked_context(aTHX_ self)->GetDimensions();
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSViv(size.x)));
            PUSHs(sv_2mortal(newSViv(size.y)));
        }

void
set_dimensions(self, width, height)
    SV* self
    int width
    int height
    CODE:
        validate_dimensions(aTHX_ width, height);
        checked_context(aTHX_ self)->SetDimensions({width, height});

SV *
load_document(self, path)
    SV* self
    SV* path
    CODE:
        {
            auto* ctx = checked_context(aTHX_ self);
            RETVAL = wrap_element(aTHX_ self, ctx->LoadDocument(path_string(aTHX_ path)), Kind::Document);
        }
    OUTPUT:
        RETVAL

SV *
load_document_from_string(self, rml, source_url = &PL_sv_undef)
    SV* self
    SV* rml
    SV* source_url
    CODE:
        {
            auto* ctx = checked_context(aTHX_ self);
            auto source = SvOK(source_url) ? path_string(aTHX_ source_url) : Rml::String();
            RETVAL = wrap_element(aTHX_ self,
                ctx->LoadDocumentFromMemory(text_string(aTHX_ rml), source), Kind::Document);
        }
    OUTPUT:
        RETVAL

bool
update(self)
    SV* self
    CODE:
        RETVAL = checked_context(aTHX_ self)->Update();
    OUTPUT:
        RETVAL

bool
render(self)
    SV* self
    CODE:
        RETVAL = checked_context(aTHX_ self)->Render();
    OUTPUT:
        RETVAL

void
close(self)
    SV* self
    CODE:
        {
            auto* h = checked(aTHX_ self, Kind::Context);
            Rml::RemoveContext(h->context);
            contexts.erase(h->context);
        }

MODULE = RmlUi PACKAGE = RmlUi::Document

void
show(self)
    SV* self
    CODE:
        document(aTHX_ self)->Show();

void
hide(self)
    SV* self
    CODE:
        document(aTHX_ self)->Hide();

void
close(self)
    SV* self
    CODE:
        document(aTHX_ self)->Close();

MODULE = RmlUi PACKAGE = RmlUi::Element

SV *
get_element_by_id(self, id)
    SV* self
    SV* id
    CODE:
        {
            auto* e = element(aTHX_ self);
            RETVAL = wrap_element(aTHX_ self, e->GetElementById(text_string(aTHX_ id)), Kind::Element);
        }
    OUTPUT:
        RETVAL

SV *
tag_name(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetTagName());
    OUTPUT:
        RETVAL

SV *
id(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetId());
    OUTPUT:
        RETVAL

bool
is_visible(self)
    SV* self
    CODE:
        RETVAL = element(aTHX_ self)->IsVisible(true);
    OUTPUT:
        RETVAL

SV *
get_attribute(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            const auto* value = e->GetAttribute(text_string(aTHX_ name));
            RETVAL = value ? text_sv(aTHX_ value->Get<Rml::String>()) : newSV(0);
        }
    OUTPUT:
        RETVAL

void
set_attribute(self, name, value)
    SV* self
    SV* name
    SV* value
    CODE:
        {
            auto* e = element(aTHX_ self);
            e->SetAttribute(text_string(aTHX_ name), text_string(aTHX_ value));
        }

void
remove_attribute(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            e->RemoveAttribute(text_string(aTHX_ name));
        }

SV *
get_property(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            const auto* value = e->GetProperty(text_string(aTHX_ name));
            RETVAL = value ? text_sv(aTHX_ value->ToString()) : newSV(0);
        }
    OUTPUT:
        RETVAL

bool
set_property(self, name, value)
    SV* self
    SV* name
    SV* value
    CODE:
        {
            auto* e = element(aTHX_ self);
            RETVAL = e->SetProperty(text_string(aTHX_ name), text_string(aTHX_ value));
        }
    OUTPUT:
        RETVAL

void
remove_property(self, name)
    SV* self
    SV* name
    CODE:
        {
            auto* e = element(aTHX_ self);
            e->RemoveProperty(text_string(aTHX_ name));
        }

SV *
get_inner_rml(self)
    SV* self
    CODE:
        RETVAL = text_sv(aTHX_ element(aTHX_ self)->GetInnerRML());
    OUTPUT:
        RETVAL

void
set_inner_rml(self, rml)
    SV* self
    SV* rml
    CODE:
        {
            auto* e = element(aTHX_ self);
            e->SetInnerRML(text_string(aTHX_ rml));
        }
