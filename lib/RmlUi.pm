package RmlUi;

use strict;
use warnings;
use XSLoader;
use Scalar::Util qw(blessed);

our $VERSION = '0.01';
XSLoader::load(__PACKAGE__, $VERSION);

my %callbacks;
my $render_backend;
my $next_listener = 0;
our $_native_depth = 0;

my @renderer_methods = qw(
    compile_geometry render_geometry release_geometry
    load_texture generate_texture release_texture
    enable_scissor_region set_scissor_region
);

sub _render_call {
    my ($method, @args) = @_;
    local $@;
    # Keep the guard through return-value normalization and destruction.
    # XS also guards every native entry point that touches the DOM.
    my $backend = $render_backend;
    local $_native_depth = 1;
    die "No RmlUi renderer installed" unless defined $backend;
    return 1 if $method eq 'set_transform' && !$backend->can($method);
    my $value = $backend->$method(@args);
    if ($method eq 'load_texture') {
        return undef unless defined $value;
        die "load_texture must return undef or [width, height]"
            unless ref($value) eq 'ARRAY' && @$value == 2;
        my @dims;
        for my $dimension (@$value) {
            die "Invalid texture dimension" unless defined $dimension &&
                !ref($dimension) && $dimension =~ /\A[0-9]+\z/ &&
                $dimension > 0 && $dimension <= 2147483647;
            push @dims, 0 + $dimension;
        }
        return \@dims;
    }
    return $value ? 1 : 0
        if $method eq 'compile_geometry' || $method eq 'generate_texture';
    return 1;
}

sub _invoke_event {
    my ($token, $event) = @_;
    my $callback = $callbacks{$token};
    $callback->($event) if $callback;
    return;
}

# Callback exceptions are caught by XS and propagated only after the
# outermost native call has finished. Detached closures are released
# here too, so user destructors never run inside native OnDetach.
sub _native_call {
    my ($native, @args) = @_;
    if ($_native_depth) {
        return $native->(@args);
    }
    my ($result, $ok, $error);
    {
        local $_native_depth = 1;
        local $@;
        $ok = eval { $result = $native->(@args); 1 };
        $error = $@ unless $ok;
    }
    my $event_error = _take_event_error();
    my @detached = _take_detached_listeners();
    delete @callbacks{@detached};
    die $error unless $ok;
    die $event_error if defined $event_error;
    return $result;
}

sub _add_listener {
    my ($self, $type, $callback, $capture) = @_;
    die "Expected a nonempty event name" unless defined $type && !ref($type) && length($type);
    die "Expected a CODE reference" unless ref($callback) eq 'CODE';
    my $token = ++$next_listener;
    $callbacks{$token} = $callback;
    my ($ok, $error);
    {
        local $@;
        $ok = eval {
            _native_call(\&RmlUi::Element::_add_event_listener, $self, "$type", $token, $capture ? 1 : 0);
            1;
        };
        $error = $@ unless $ok;
    }
    unless ($ok) {
        delete $callbacks{$token};
        die $error;
    }
    return $token;
}

sub _dispatch {
    my ($self, $type, $params) = @_;
    die "Expected a nonempty event name" unless defined $type && !ref($type) && length($type);
    $params = {} unless defined $params;
    die "Expected a hash reference" unless ref($params) eq 'HASH';
    my %values;
    for my $key (keys %$params) {
        my $value = $params->{$key};
        die "Event parameters must be defined scalars" unless defined $value && !ref($value);
        $values{$key} = "$value";
    }
    return _native_call(\&RmlUi::Element::_dispatch_event, $self, "$type", \%values);
}

# Install the native-call boundary for operations that can emit events or
# detach listeners. Pure getters remain direct XS calls.
{
    no strict 'refs';
    no warnings 'redefine';
    for my $name (qw(
        RmlUi::create_context
        RmlUi::load_font_face
        RmlUi::Context::set_density_independent_pixel_ratio
        RmlUi::Context::process_mouse_move
        RmlUi::Context::process_mouse_button_down
        RmlUi::Context::process_mouse_button_up
        RmlUi::Context::process_mouse_wheel
        RmlUi::Context::process_mouse_leave
        RmlUi::Context::process_key_down
        RmlUi::Context::process_key_up
        RmlUi::Context::process_text_input
        RmlUi::Element::focus
        RmlUi::Element::blur
        RmlUi::Element::set_scroll_offset
        RmlUi::Context::set_dimensions
        RmlUi::Context::load_document
        RmlUi::Context::load_document_from_string
        RmlUi::Context::update
        RmlUi::Context::render
        RmlUi::Context::close
        RmlUi::Document::show
        RmlUi::Document::hide
        RmlUi::Document::close
        RmlUi::Element::set_attribute
        RmlUi::Element::remove_attribute
        RmlUi::Element::set_property
        RmlUi::Element::remove_property
        RmlUi::Element::set_inner_rml
        RmlUi::Element::append_element
        RmlUi::Element::insert_element_before
        RmlUi::Element::append_text
        RmlUi::Element::move_child
        RmlUi::Element::remove_child
        RmlUi::Element::remove_event_listener
    )) {
        my $native = \&{$name};
        *{$name} = sub { _native_call($native, @_) };
    }
    my $initialize = \&RmlUi::initialize;
    *RmlUi::initialize = sub {
        die "Usage: RmlUi::initialize(renderer => \$backend)"
            if @_ && (@_ != 2 || !defined $_[0] || $_[0] ne 'renderer');
        if (RmlUi::is_initialized()) {
            die "Cannot change renderer while RmlUi is initialized" if @_;
            return $initialize->();
        }
        my $backend = @_ ? $_[1] : undef;
        if (defined $backend) {
            die "Renderer must be an object" unless blessed($backend);
            for my $method (@renderer_methods) {
                die "Renderer is missing $method" unless $backend->can($method);
            }
        }
        $render_backend = $backend;
        my ($ok, $result, $error);
        {
            local $@;
            $ok = eval { $result = $initialize->(defined $backend ? 1 : 0); 1 };
            $error = $@ unless $ok;
        }
        $render_backend = undef unless $ok && $result;
        die $error unless $ok;
        return $result;
    };
    my $shutdown = \&RmlUi::shutdown;
    *RmlUi::shutdown = sub {
        my $error = $shutdown->();
        %callbacks = ();
        $render_backend = undef;
        die $error if defined $error;
        return;
    };
}

sub CLONE {
    $render_backend = undef;
    %callbacks = ();
    $_native_depth = 0;
}

END {
    RmlUi::_shutdown_at_end() if defined &RmlUi::_shutdown_at_end;
    %callbacks = ();
    $render_backend = undef;
}

package RmlUi::_Handle;

# Native state belongs to the interpreter that initialized the library.
sub CLONE_SKIP { 1 }

package RmlUi::Context;
our @ISA = ('RmlUi::_Handle');

package RmlUi::Element;
our @ISA = ('RmlUi::_Handle');
sub add_event_listener { RmlUi::_add_listener(@_) }
sub dispatch_event { RmlUi::_dispatch(@_) }

package RmlUi::Document;
our @ISA = ('RmlUi::Element');

1;

__END__

=head1 NAME

RmlUi - Native Perl bindings for RmlUi

=head1 SYNOPSIS

    use RmlUi;

    RmlUi::initialize() or die "RmlUi initialization failed";
    my $context = RmlUi::create_context('main', 800, 600)
        or die "Context creation failed";

    my $doc = $context->load_document_from_string(
        '<rml><body><div id="message">Hello</div></body></rml>'
    ) or die "Document loading failed";

    my $element = $doc->get_element_by_id('message');
    $element->set_inner_rml('Hello from Perl');
    $element->set_property('color', '#ffffff');
    $doc->show;
    $context->update;
    $context->render; # headless in this checkpoint

    $doc->close;
    $context->update;
    $context->close;
    RmlUi::shutdown();

=head1 DESCRIPTION

Low-level, renderer-neutral and event-loop-neutral bindings for RmlUi.
By default the binding installs a no-op renderer and uses RmlUi's
default system and file interfaces. Supply a renderer object at initialization
to receive native geometry, texture and scissor calls. RmlUi itself does not
open windows or present frames. See L<RmlUi::Renderer>.

=head1 FUNCTIONS

C<version()> returns the linked native library version. C<initialize()>
and C<shutdown()> are idempotent when called without options.
C<initialize(renderer =E<gt> $backend)> installs an application-provided
renderer for the entire runtime; it cannot be replaced until shutdown. C<is_initialized()> reports whether
the calling interpreter owns the initialized runtime.

C<create_context($name, $width, $height)> returns a context or undef
if creation fails. Dimensions must be positive; names must not be empty.

C<load_font_face($path, $fallback = 0, $face_index = 0)> loads a font
file through RmlUi's file interface. Returns true on success. Load
fonts after initialization and before laying out documents with text.

=head1 OBJECTS

All object handles are borrowed references. Releasing a Perl handle
does not destroy a native context, document or element. Use C<close>
explicitly for contexts and documents. C<is_valid> tests handle
validity. Other methods throw on stale or fabricated handles. Missing elements,
attributes and unknown properties return undef.

=head2 RmlUi::Context

C<name>, C<dimensions> (two-element list), C<set_dimensions($w, $h)>,
C<load_document($path)>, C<load_document_from_string($rml, $source_url = '')>,
C<update>, C<render>, C<close>.

C<density_independent_pixel_ratio>, C<set_density_independent_pixel_ratio($ratio)>,
C<next_update_delay> (seconds, possibly infinity), C<focus_element>,
C<hover_element>, C<is_mouse_interacting>.

Input methods: C<process_mouse_move($x, $y, $modifiers = 0)>,
C<process_mouse_button_down($button, $modifiers = 0)>,
C<process_mouse_button_up($button, $modifiers = 0)>,
C<process_mouse_wheel($x, $y, $modifiers = 0)>,
C<process_mouse_leave>, C<process_key_down($key, $modifiers = 0)>,
C<process_key_up($key, $modifiers = 0)>, C<process_text_input($text)>.

Mouse buttons are 0 (left), 1 (right), 2 (middle). Key and modifier
constants are available from L<RmlUi::Input>. Native input results are
returned unchanged: for mouse movement/buttons/leave, true means the
mouse is not interacting with RmlUi; for key/text/wheel, the result is
the native propagation result. Send input explicitly from your own backend.
Input methods must not be called recursively from an event callback.

=head2 RmlUi::Document

Inherits element methods. Also provides C<show>, C<hide>, C<close>.
Closing invalidates the document and its elements immediately from Perl's
perspective, even if native destruction is deferred until C<update>.

=head2 RmlUi::Element

C<get_element_by_id($id)>, C<tag_name>, C<id>, C<is_visible>,
C<get_attribute($name)>, C<set_attribute($name, $value)>,
C<remove_attribute($name)>, C<get_property($name)>,
C<set_property($name, $value)>, C<remove_property($name)>,
C<get_inner_rml>, C<set_inner_rml($rml)>.

Strings containing markup or DOM values are Perl character strings;
the binding converts them to UTF-8 for RmlUi. File paths are passed
as Perl's underlying byte representation.

C<focus($visible = 0)>, C<blur>, C<bounding_box> (x, y, width,
height of the untransformed main border box in context coordinates),
C<client_size>, C<scroll_size>, C<scroll_offset> (two-element lists),
C<set_scroll_offset($x, $y)>. Update the context before inspecting layout.
Focus, blur and scroll changes are not allowed during callbacks.

=head2 DOM construction

    my $row = $element->append_element('div');
    $row->set_attribute('class', 'row');
    $row->append_text('Plain text, not markup');
    $element->insert_element_before('div', $row);

C<parent_element>, C<child_count>, C<child($index)> inspect the DOM.
Child indices are zero-based; absent children return undef. The parent
of a document is not exposed.

C<append_element($tag)>, C<insert_element_before($tag, $child)>,
C<append_text($text)> create and attach native elements in one operation.
They return borrowed handles (or undef on creation failure).

C<move_child($child, $before = undef)> moves an existing element into
this parent in the same document, optionally before a direct child.
Existing handles remain valid. C<remove_child($child)> destroys a
direct DOM child and its descendants, invalidating their handles; it
returns false when the element is not a direct DOM child.
Moves across documents and cycles are rejected. Structural operations
are forbidden inside event callbacks.

=head1 EVENT LISTENERS

    my $token = $element->add_event_listener('click', sub {
        my ($event) = @_;
        print $event->{type}, "\n";
        $event->{current_target}->set_property('color', 'red');
    });

    $element->dispatch_event('click', { button => 0 });
    $element->remove_event_listener($token);

C<add_event_listener($type, $callback, $capture = 0)> returns a numeric
listener token. The element retains the callback until removal, native
element destruction, or runtime shutdown. Removing a listener returns
true if it was attached to that element. A listener can remove itself.

Callbacks receive a blessed RmlUi::Event hash reference with C<type>, C<phase> (capture,
target or bubble), C<target>, C<current_target> (checked element handles,
or undef if no live document owns the element), and C<parameters> (a
copied hash of supported scalar values; unsupported native types are
undef). The snapshot may outlive the event. During its callback only, call
C<is_interruptible>, C<stop_propagation> or C<stop_immediate_propagation>
on the event object. C<is_active> reports whether these methods are
currently available; calling them on an expired snapshot throws. Synthetic event parameters
are strings in this checkpoint. C<dispatch_event> returns the native
propagation result.

Callback exceptions are rethrown after the outermost native operation
finishes, including operations such as document close. Additional Perl
listeners are skipped after the first exception. The native operation
may already have completed and is not rolled back.

Callbacks may read DOM state, change CSS properties, and remove
listeners. Structural DOM changes, attribute changes, document/context
lifecycle operations, recursive event dispatch, and listener addition
are rejected during callbacks in this checkpoint. Perform these after
the enclosing native call returns. Runtime shutdown suppresses callbacks.

=head1 LIMITATIONS

One interpreter and thread may own the native runtime at a time.
Handles are not transferable to Perl ithreads. A competing interpreter
cannot initialize the runtime until the owner shuts it down. Forking an initialized
runtime is unsupported. Real rendering is deferred to later checkpoints. Explicit shutdown is recommended; an END block
also shuts down the runtime when its owning interpreter exits.

=head1 LICENSE

MIT. See LICENSE.

=cut
