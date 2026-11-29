package RmlUi;

use strict;
use warnings;
use XSLoader;

our $VERSION = '0.01';
XSLoader::load(__PACKAGE__, $VERSION);

END { RmlUi::_shutdown_at_end() if defined &RmlUi::_shutdown_at_end }

package RmlUi::_Handle;

# Native state belongs to the interpreter that initialized the library.
sub CLONE_SKIP { 1 }

package RmlUi::Context;
our @ISA = ('RmlUi::_Handle');

package RmlUi::Element;
our @ISA = ('RmlUi::_Handle');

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
The first implementation installs a no-op renderer and uses RmlUi's
default system and file interfaces. It does not open windows or display
pixels. Rendering backend integration and Perl event callbacks are not
yet implemented.

=head1 FUNCTIONS

C<version()> returns the linked native library version. C<initialize()>
and C<shutdown()> are idempotent. C<is_initialized()> reports whether
the calling interpreter owns the initialized runtime.

C<create_context($name, $width, $height)> returns a context or undef
if creation fails. Dimensions must be positive; names must not be empty.

=head1 OBJECTS

All object handles are borrowed references. Releasing a Perl handle
does not destroy a native context, document or element. Use C<close>
explicitly for contexts and documents. C<is_valid> tests handle
validity. Other methods throw on stale handles. Missing elements,
attributes and unknown properties return undef.

=head2 RmlUi::Context

C<name>, C<dimensions> (two-element list), C<set_dimensions($w, $h)>,
C<load_document($path)>, C<load_document_from_string($rml, $source_url = '')>,
C<update>, C<render>, C<close>.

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

=head1 LIMITATIONS

One interpreter and thread may own the native runtime at a time.
Handles are not transferable to Perl ithreads. Forking an initialized
runtime is unsupported. Native callbacks and real rendering are deferred
to later checkpoints. Explicit shutdown is recommended; an END block
also shuts down the runtime when its owning interpreter exits.

=head1 LICENSE

MIT. See LICENSE.

=cut
