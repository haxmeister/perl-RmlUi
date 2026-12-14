use strict;
use warnings;
use utf8;
use Scalar::Util qw(weaken);
use Test::More;
use RmlUi;

RmlUi::initialize();
my $a = RmlUi::create_context('event_a', 320, 240);
my $b = RmlUi::create_context('event_b', 320, 240);
# These headless tests also run native text layout. Load the same bundled
# font as the window backend, without requiring a display.
RmlUi::_default_font($a);
RmlUi::_default_font($b);
my $m = $a->create_data_model('status', { message => 'Ready', count => 7 });
my $other = $b->create_data_model('status', { message => 'Other', count => 9 });
my (@args, @order, $saved, @rejected);
$m->bind_event_callback(select_item => sub {
    my ($event, @values) = @_;
    $saved = $event;
    push @args, \@values;
    push @order, 'event';
    ok($event->is_active, 'named callback has active event');
    push @rejected, map { !eval { $_->(); 1 } } (
        sub { $m->get('message') },
        sub { $m->set(message => 'bad') },
        sub { $a->update },
        sub { $a->close },
        sub { $b->update },
        sub { RmlUi::shutdown() },
        sub { $m->bind_event_callback(extra => sub {}) },
    );
    RmlUi::defer(sub {
        ok(!$event->is_active, 'event expires before deferred work');
        $m->set(message => $values[0]);
        push @order, 'deferred';
    });
});
my @other;
$other->bind_event_callback(select_item => sub { shift; push @other, [@_] });
$other->bind_event_callback(fail => sub {});
$other->bind_event_callback(stop => sub {});
my $ran = 0;
$m->bind_event_callback(fail => sub {
    RmlUi::defer(sub { ++$ran });
    die "model callback failure\n";
});
$m->bind_event_callback(stop => sub {
    my ($event) = @_;
    $event->stop_propagation;
});
sub make_callback { my $value = shift; return sub { $value } }
my $closure = make_callback(1);
my $weak = $closure;
weaken($weak);
$m->bind_event_callback(keep => $closure);
undef $closure;
ok(defined $weak, 'context retains callback');
for my $name ('select_item', 'message', 'true', 'bad.name', '') {
    ok(!eval { $m->bind_event_callback($name => sub {}); 1 }, 'invalid or duplicate name rejected');
}
ok(!eval { $m->bind_event_callback(invalid => 42); 1 }, 'requires code reference');

my $rml = <<'RML';
<rml><body data-model="status">
<div id="text">{{message}}</div>
<button id="select" data-event-click="select_item('café', count, count + 2)">Select</button>
<button id="fail" data-event-click="fail()">Fail</button>
<div id="parent"><button id="stop" data-event-click="stop()">Stop</button></div>
</body></rml>
RML
my $da = $a->load_document_from_string($rml);
my $db = $b->load_document_from_string($rml);
$da->show;
$db->show;
$a->update;
$b->update;
my $button = $da->get_element_by_id('select');
$button->dispatch_event('click');
is_deeply($args[0], ['café', 7, 9], 'native arguments copied in order');
is_deeply(\@order, ['event', 'deferred'], 'deferred work runs after native callback');
is(scalar(grep { $_ } @rejected), 7, 'model, context and runtime reentry rejected');
is($saved->{type}, 'click', 'event snapshot retained');
ok(!$saved->is_active, 'saved event inactive');
is($m->get('message'), 'café', 'deferred model write succeeded');
is($da->get_element_by_id('text')->get_inner_rml, 'Ready', 'no implicit update');
$a->update;
is($da->get_element_by_id('text')->get_inner_rml, 'café', 'native binding updated');
is_deeply(\@other, [], 'other context not called');
$db->get_element_by_id('select')->dispatch_event('click');
is_deeply($other[0], ['café', 9, 11], 'same action name in second context independent');

my $fail = $da->get_element_by_id('fail');
ok(!eval { $fail->dispatch_event('click'); 1 }, 'callback error propagates');
is($@, "model callback failure\n", 'original error retained');
is($ran, 0, 'failed callback discards deferred work');
$button->dispatch_event('click');
is(scalar @args, 2, 'later event works after failure');

my $bubble = 0;
$da->get_element_by_id('parent')->add_event_listener(click => sub { ++$bubble });
$da->get_element_by_id('stop')->dispatch_event('click');
is($bubble, 0, 'named callback may stop propagation');

# A callback not capturing the model survives loss of its wrapper.
my $drop = $a->create_data_model('drop', {});
my $called = 0;
$drop->bind_event_callback(run => sub { ++$called });
my $drop_rml = '<rml><body data-model="drop"><button id="run" data-event-click="run()">Run</button></body></rml>';
undef $drop;
my $dd = $a->load_document_from_string($drop_rml);
$dd->get_element_by_id('run')->dispatch_event('click');
is($called, 1, 'dropped wrapper does not remove callback');
$dd->close;
$a->update;
$dd = $a->load_document_from_string($drop_rml);
$dd->get_element_by_id('run')->dispatch_event('click');
is($called, 2, 'callback survives document reload');

$a->close;
ok(!defined $weak, 'context close releases callback closure');
ok(!$m->is_valid && $other->is_valid, 'only closed context expires');
ok(!eval { $m->bind_event_callback(stale => sub {}); 1 }, 'stale registration rejected');
$db->get_element_by_id('select')->dispatch_event('click');
is(scalar @other, 2, 'other context callback survives');
my $again = RmlUi::create_context('event_a', 100, 100);
my $new = $again->create_data_model('status', {});
my $shutdown_cb = make_callback(2);
my $shutdown_weak = $shutdown_cb;
weaken($shutdown_weak);
$new->bind_event_callback(select_item => $shutdown_cb);
undef $shutdown_cb;
RmlUi::shutdown();
ok(!defined $shutdown_weak, 'shutdown releases callback closure');
ok(!$new->is_valid && !$other->is_valid, 'shutdown expires models');

is(system($^X, '-Mblib', '-MRmlUi', '-e',
    'RmlUi::initialize(); our $c=RmlUi::create_context("end",100,100); RmlUi::_default_font($c); our $m=$c->create_data_model("status",{}); $m->bind_event_callback(run=>sub{}); our $d=$c->load_document_from_string(q{<rml><body data-model="status"><button data-event-click="run()">Run</button></body></rml>});'), 0,
    'END teardown with named event callback');
done_testing;
