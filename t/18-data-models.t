use strict;
use warnings;
use utf8;
use Config;
use Test::More;
use RmlUi;

RmlUi::initialize();
my $a = RmlUi::create_context('a', 320, 240);
my $b = RmlUi::create_context('b', 320, 240);
# These headless tests also run native text layout. Load the same bundled
# font as the window backend, without requiring a display.
RmlUi::_default_font($a);
RmlUi::_default_font($b);
my $input = { message => 'Ready', progress => 0, code => '007' };
my $m = $a->create_data_model('status', $input);
isa_ok($m, 'RmlUi::DataModel');
ok($m->is_valid, 'live model');
$input->{message} = 'not shared';
is($m->get('message'), 'Ready', 'input copied');
is($m->get('code'), '007', 'numeric string preserved');
my $other = $b->create_data_model('status', { message => 'Other', progress => 1 });
my $extra = $a->create_data_model('extra', { message => 'Extra' });

my $rml = '<rml><body data-model="status"><div id="text">{{message}}</div>'
    . '<div id="progress">{{progress}}%</div>'
    . '<div id="fill" data-style-width="progress + \'%\'"></div>'
    . '<div id="complete" data-if="progress >= 100">Complete</div>'
    . '<button id="write" data-event-click="progress = 7">Write</button></body></rml>';
my $da = $a->load_document_from_string($rml);
my $db = $b->load_document_from_string($rml);
$da->show;
$db->show;
$a->update;
$b->update;
my $text = $da->get_element_by_id('text');
my $progress = $da->get_element_by_id('progress');
my $fill = $da->get_element_by_id('fill');
my $complete = $da->get_element_by_id('complete');
is($text->get_inner_rml, 'Ready', 'native text binding');
is($progress->get_inner_rml, '0%', 'native numeric binding');
is($fill->get_property('width'), '0%', 'native style binding');
is($complete->get_property('display'), 'none', 'native conditional binding');
ok(!$m->_test_is_dirty('progress'), 'update clears dirty root');
ok(!$m->set(progress => 0), 'equal value is not a change');
ok(!$m->_test_is_dirty('progress'), 'equal value does not dirty root');
ok($m->set(progress => 100), 'changed value');
ok($m->_test_is_dirty('progress'), 'changed root dirty');
ok(!$m->_test_is_dirty('message'), 'unrelated root remains clean');
ok($m->set(message => 'café'), 'Unicode update');
is($progress->get_inner_rml, '0%', 'no implicit context update');
is($m->get('progress'), 100, 'get sees latest value');
$a->update;
is($text->get_inner_rml, 'café', 'Unicode reaches native text');
$m->set(message => '<button id="injected">Unsafe</button>');
$a->update;
ok(!$da->get_element_by_id('injected'), 'text binding does not parse supplied markup');
$m->set(message => 'café');
$a->update;
is($progress->get_inner_rml, '100%', 'text updated');
is($fill->get_property('width'), '100%', 'style updated');
isnt($complete->get_property('display'), 'none', 'condition updated');
is($db->get_element_by_id('text')->get_inner_rml, 'Other', 'other context untouched');
is($extra->get('message'), 'Extra', 'other model untouched');
my $write = $da->get_element_by_id('write');
$write->dispatch_event('click');
is($m->get('progress'), 100, 'native RML assignment cannot write the binding');
my ($callback_set, $callback_get);
$write->add_event_listener(click => sub {
    $callback_set = eval { $m->set(progress => 23); 1 };
    $callback_get = eval { $m->get('progress'); 1 };
});
$write->dispatch_event('click');
ok(!$callback_set && !$callback_get, 'model access rejected during native event callback');
is($m->get('progress'), 100, 'callback cannot change model');

for my $value ('', '000', -12, 1.25, 0) {
    $m->set(code => $value);
    is($m->get('code'), $value, 'scalar round trip');
}
my $copy = $m->get('message');
$copy = 'changed copy';
is($m->get('message'), 'café', 'get returns copy');
for my $bad (undef, [], {}, sub {}, "bad\0text") {
    ok(!eval { $m->set(code => $bad); 1 }, 'bad scalar rejected');
}
my $inf = 0 + 'Inf';
my $nan = 0 + 'NaN';
for my $bad ($inf, $nan) {
    ok(!eval { $m->set(code => $bad); 1 }, 'nonfinite number rejected');
}
is($m->get('code'), 0, 'failed set leaves old value');
my $dual = '007';
my $numeric = 0 + $dual;
$m->set(code => $dual);
is($m->get('code'), '007', 'string flag wins over numeric flag');
my $latin = pack('C*', 99, 97, 102, 233);
$m->set(code => $latin);
is($m->get('code'), 'café', 'Latin-1 bytes converted to UTF-8');
for my $bad ("\x{d800}", "\x{110000}") {
    ok(!eval { $m->set(code => $bad); 1 }, 'non-Unicode code point rejected');
}
is($m->get('code'), 'café', 'invalid Unicode leaves previous value intact');
my $big = 9007199254740991;
ok($m->set(code => $big), 'safe large number accepted on all Perl builds');
ok($m->get('code') == $big, 'large number round trips without truncation');
{
    package Local::ModelTie;
    sub TIEHASH { bless {}, shift }
    sub FIRSTKEY { die "tied hash should not be iterated" }
}
tie my %tied, 'Local::ModelTie';
ok(!eval { $a->create_data_model('tied', \%tied); 1 }, 'tied hash rejected');
like($@, qr/plain hash reference/, 'no tied iteration');
ok(!eval { $m->set(new_key => 1); 1 }, 'unknown set key');
ok(!eval { $m->get('new_key'); 1 }, 'unknown get key');
ok(!eval { $a->create_data_model('status', {}); 1 }, 'duplicate model');
for my $bad ('', '1key', 'has.dot', 'true', 'it_index') {
    ok(!eval { $a->create_data_model('bad', { $bad => 1 }); 1 }, 'bad root name');
}
ok(!eval { $a->create_data_model('bad', { good => 1, bad => sub {} }); 1 },
    'invalid initial values rejected atomically');
my $retry = $a->create_data_model('bad', { good => 1 });
ok($retry->is_valid, 'failed creation leaves name reusable');
SKIP: {
    skip 'requires 64-bit integer Perl', 3 unless $Config{ivsize} >= 8;
    my $large = 9007199254740991;
    ok(!$m->set(code => $large), 'equal large integer does not change model');
    is($m->get('code'), $large, 'no integer rounding');
    ok(!eval { $m->set(code => $large + 1); 1 }, 'unsafe integer rejected');
}

my $id = $$m;
my $fake = bless \$id, 'RmlUi::DataModel';
ok(!$fake->is_valid, 'forged handle rejected');
ok(!eval { $fake->get('message'); 1 }, 'forged get rejected');
undef $fake;
ok($m->is_valid, 'genuine handle survives');
$da->close;
$a->update;
my $reload = $a->load_document_from_string($rml);
$reload->show;
$a->update;
is($reload->get_element_by_id('text')->get_inner_rml, 'café', 'document reload keeps model');
undef $m;
$a->update;
is($reload->get_element_by_id('text')->get_inner_rml, 'café', 'dropping wrapper keeps model');
$a->close;
ok(!$extra->is_valid && !$retry->is_valid, 'context close expires models');
ok(!eval { $extra->get('message'); 1 }, 'stale model throws');
ok($other->is_valid, 'other context survives');
my $again = RmlUi::create_context('a', 100, 100);
my $new = $again->create_data_model('extra', { message => 'New' });
ok($new->is_valid && !$extra->is_valid, 'context name reuse does not revive model');
RmlUi::shutdown();
ok(!$new->is_valid && !$other->is_valid, 'shutdown expires models');
RmlUi::initialize();
my $next = RmlUi::create_context('a', 100, 100);
my $next_model = $next->create_data_model('extra', { message => 'Next' });
ok($next_model->is_valid && !$new->is_valid, 'runtime reuse does not revive model');
RmlUi::shutdown();

is(system($^X, '-Mblib', '-MRmlUi', '-e',
    'RmlUi::initialize(); our $c=RmlUi::create_context("end",100,100); RmlUi::_default_font($c); our $m=$c->create_data_model("status",{message=>"Ready"}); our $d=$c->load_document_from_string(q{<rml><body data-model="status">{{message}}</body></rml>}); $c->update;'), 0,
    'END teardown with live model and document');
done_testing;
