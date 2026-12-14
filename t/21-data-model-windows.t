use strict;
use warnings;
use Test::More;
use Scalar::Util qw(weaken);
use RmlUi;

plan skip_all => 'set RMLUI_TEST_WINDOW=1 for native data model windows'
    unless $ENV{RMLUI_TEST_WINDOW};

my $rml = <<'RML';
<rml><head><style>
body { font-size: 16px; }
/* RmlUi defaults to inline display, even for a div. An empty inline
   element does not produce the fixed-size box needed for pixel sampling. */
#marker { display: block; width: 40px; height: 40px; }
</style></head><body data-model="status">
<div id="text">{{message}}</div>
<div id="count">{{items.size}}</div>
<div id="rows"><div data-for="item : items">{{item.name}}</div></div>
<div id="marker" data-style-background-color="color"></div>
<button id="key" data-event-keydown="choose(message)">Key</button>
<button id="close" data-event-click="finish()">Close</button>
</body></rml>
RML

sub make_view {
    my ($ctx, $message, $color, $calls) = @_;
    my $window = $ctx->window;
    my $model = $ctx->create_data_model('status', {
        message => $message,
        color => $color,
        items => [{ name => $message }],
    });
    $model->bind_event_callback(choose => sub {
        my ($event, $value) = @_;
        push @$calls, [$event->{type}, $value];
        RmlUi::defer(sub { $model->set(message => "Chosen $value") });
    });
    $model->bind_event_callback(finish => sub {
        RmlUi::defer(sub { $window->close });
    });
    my $closure = sub { return $message };
    my $weak = $closure;
    weaken($weak);
    $model->bind_event_callback(keep => $closure);
    undef $closure;
    my $doc = $ctx->load_document_from_string($rml);
    $doc->show;
    ok($ctx->update && $ctx->render, "$message initial rendering");
    # Keep the weak reference in a scalar slot, not a strong return value.
    my $lifetime = { callback => $weak };
    weaken($lifetime->{callback});
    return ($model, $doc, $lifetime);
}

sub check_color {
    my ($ctx, $doc, $expected, $label) = @_;
    my ($x, $y, $w, $h) = $doc->get_element_by_id('marker')->bounding_box;
    ok($w > 0 && $h > 0, "$label marker has layout")
        or diag("marker box: ($x, $y, $w, $h)");
    my @rgb = unpack('C3', $ctx->_test_render_pixel(int($x + $w/2), int($y + $h/2)));
    ok(!grep(abs($rgb[$_] - $expected->[$_]) > 5, 0..2),
        "$label native rendered color (@rgb)");
}

my $a = RmlUi::open_window(title => 'Model A', width => 320, height => 240);
my $b = RmlUi::create_window('second', title => 'Model B', width => 320, height => 240);
my ($wa, $wb) = ($a->window, $b->window);
my (@calls_a, @calls_b);
my ($ma, $da, $life_a) = make_view($a, 'Alpha', 'red', \@calls_a);
my ($mb, $db, $life_b) = make_view($b, 'Beta', 'blue', \@calls_b);

is($da->get_element_by_id('text')->get_inner_rml, 'Alpha', 'first model text');
is($db->get_element_by_id('text')->get_inner_rml, 'Beta', 'second model text');
check_color($a, $da, [255,0,0], 'first');
check_color($b, $db, [0,0,255], 'second');

ok($ma->set(message => 'First'), 'first scalar changed');
ok($ma->set(color => 'lime'), 'first style changed');
ok($ma->set(items => [{ name => 'One' }, { name => 'Two' }]), 'first array grew');
ok(!$mb->_test_is_dirty('items') && !$mb->_test_is_dirty('message'),
    'second model still clean');
ok($a->update && $a->render, 'first model changes rendered');
ok($b->update && $b->render, 'second model rendered independently');
is($da->get_element_by_id('count')->get_inner_rml, '2', 'first array size changed');
like($da->get_element_by_id('rows')->get_inner_rml, qr/>Two</, 'native loop grew');
is($db->get_element_by_id('count')->get_inner_rml, '1', 'second array unchanged');
is($db->get_element_by_id('text')->get_inner_rml, 'Beta', 'second text unchanged');
check_color($a, $da, [0,255,0], 'updated first');
check_color($b, $db, [0,0,255], 'unchanged second');

RmlUi::pump_events();
my ($ka, $kb) = map { $_->get_element_by_id('key') } ($da, $db);
ok($ka->focus && $kb->focus, 'independent key targets');
ok($b->_test_push_event('keydown'), 'queue SDL key for second window');
ok(RmlUi::pump_events() > 0, 'pump second window event');
is_deeply(\@calls_a, [], 'first model callback not called');
is_deeply(\@calls_b, [['keydown', 'Beta']], 'second callback receives its own value');
is($mb->get('message'), 'Chosen Beta', 'second deferred write');
ok($a->_test_push_event('keydown'), 'queue SDL key for first window');
ok(RmlUi::pump_events() > 0, 'pump first window event');
is_deeply(\@calls_a, [['keydown', 'First']], 'first callback receives its own value');
is(scalar @calls_b, 1, 'second callback not repeated');
is($ma->get('message'), 'Chosen First', 'first deferred write');
ok($a->update && $a->render && $b->update && $b->render, 'both windows render after callbacks');

ok(defined $life_a->{callback} && defined $life_b->{callback}, 'both closures retained');
$da->get_element_by_id('close')->dispatch_event('click');
ok(!$wa->is_valid && !$a->is_valid && !$ma->is_valid, 'named deferred close expires first window and model');
ok(!defined $life_a->{callback}, 'first window releases model closures');
ok($wb->is_valid && $mb->is_valid && defined $life_b->{callback}, 'second window and callbacks survive');
ok(!eval { $ma->set(message => 'stale'); 1 }, 'stale model rejected');
ok($mb->set(items => []), 'surviving model can shrink array');
ok($b->update && $b->render, 'surviving context renders');
is($db->get_element_by_id('count')->get_inner_rml, '0', 'surviving view updates');
check_color($b, $db, [0,0,255], 'surviving second');

my $c = RmlUi::create_window('main', title => 'Model C', width => 320, height => 240);
my @calls_c;
my ($mc, $dc, $life_c) = make_view($c, 'Gamma', 'red', \@calls_c);
ok($mc->is_valid && !$ma->is_valid, 'reused context name cannot revive old model');
$c->window->close;
ok(!$mc->is_valid && !defined $life_c->{callback}, 'reused window closes cleanly');
$wb->close;
ok(!RmlUi::is_initialized(), 'last window shuts down runtime');
ok(!$mb->is_valid && !defined $life_b->{callback}, 'last window releases its model and closures');

my $d = RmlUi::open_window(width => 320, height => 240);
my $e = RmlUi::create_window('second', width => 320, height => 240);
my (@calls_d, @calls_e);
my ($md, $dd, $life_d) = make_view($d, 'Restart A', 'red', \@calls_d);
my ($me, $de, $life_e) = make_view($e, 'Restart B', 'blue', \@calls_e);
ok(!$ma->is_valid && !$mb->is_valid && $md->is_valid && $me->is_valid, 'runtime reuse isolates handles');
RmlUi::shutdown();
ok(!$md->is_valid && !$me->is_valid, 'explicit shutdown expires both live models');
ok(!defined $life_d->{callback} && !defined $life_e->{callback}, 'explicit shutdown releases both callback sets');

done_testing;
