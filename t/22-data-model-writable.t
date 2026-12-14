use strict;
use warnings;
use utf8;
use Test::More;
use RmlUi;

RmlUi::initialize();
my $a = RmlUi::create_context('write_a', 320, 240);
my $b = RmlUi::create_context('write_b', 320, 240);
# These headless tests also run native text layout. Load the same bundled
# font as the window backend, without requiring a display.
RmlUi::_default_font($a);
RmlUi::_default_font($b);

for my $bad ({ writable => ['missing'] }, { writable => ['text', 'text'] },
             { writable => 'text' }, { writable => [undef] },
             { unknown => 1 }, []) {
    ok(!eval { $a->create_data_model('retry', { text => '', count => 0 }, $bad); 1 },
        'invalid option rejected before model creation');
}
ok($a->create_data_model('retry', { text => '' }), 'invalid options leave model name available');

my $m = $a->create_data_model('settings', {
    username => '',
    volume => 50,
    enabled => 0,
    info => { name => 'First' },
    items => [{ name => 'One' }],
    title => 'Locked',
    locked => { name => 'Locked child' },
}, { writable => [qw(username volume enabled info items)] });
my $other = $b->create_data_model('settings', {
    username => 'Other', volume => 10, enabled => 0,
    info => { name => 'Other' }, items => [{ name => 'Other' }],
    title => 'Locked', locked => { name => 'Locked child' },
});

my $rml = <<'RML';
<rml><body data-model="settings">
<input id="name" type="text" data-value="username"/>
<input id="range" type="range" min="0" max="100" data-value="volume"/>
<input id="check" type="checkbox" value="1" data-checked="enabled"/>
<div id="text">{{username}}</div>
<div id="volume">{{volume}}</div>
<div id="info">{{info.name}}</div>
<div id="items"><div data-for="item : items">{{item.name}}</div></div>
<button id="assign" data-event-click="volume = 75">Assign</button>
<button id="nested" data-event-click="info.name = 'Second'">Nested</button>
<input id="item_name" type="text" data-value="items[0].name"/>
<div data-alias-first="items[0]"><button id="array_assign" data-event-click="first.name = 'Two'">Array</button></div>
<button id="locked" data-event-click="title = 'Bad'">Locked</button>
<button id="locked_child" data-event-click="locked.name = 'Bad'">Locked child</button>
<button id="container" data-event-click="info = 'Bad'">Container</button>
<button id="huge" data-event-click="volume = 9007199254740992">Huge</button>
<button id="equal" data-event-click="volume = volume">Equal</button>
</body></rml>
RML
my $da = $a->load_document_from_string($rml);
my $db = $b->load_document_from_string($rml);
$da->show;
$db->show;
$a->update;
$b->update;
my $name = $da->get_element_by_id('name');
my $range = $da->get_element_by_id('range');
my $check = $da->get_element_by_id('check');
my $text = $da->get_element_by_id('text');
is($name->get_attribute('value'), '', 'initial text control value');
is(0 + $range->get_attribute('value'), 50, 'initial range value');

# Feed the native controller the same change event used by form controls.
$name->dispatch_event('change', { value => 'café' });
is($m->get('username'), 'café', 'native data-value writes Unicode text');
ok($m->_test_is_dirty('username'), 'native change dirties root');
ok(!$m->_test_is_dirty('title'), 'read-only root stays clean');
is($text->get_inner_rml, '', 'view waits for update');
$a->update;
is($text->get_inner_rml, 'café', 'native text view updated');
is($name->get_attribute('value'), 'café', 'control synchronized');
$range->dispatch_event('change', { value => '33' });
is($m->get('volume'), '33', 'native range controller writes string value');
$a->update;
is(0 + $range->get_attribute('value'), 33, 'range view synchronized');

# A real native checkbox toggle supplies a BOOL override value.
$check->dispatch_event('click');
is($m->get('enabled'), 1, 'native checkbox writes true');
$a->update;
ok(defined $check->get_attribute('checked'), 'checkbox stays checked');
$check->dispatch_event('click');
is($m->get('enabled'), 0, 'native checkbox writes false');
$a->update;
ok(!defined $check->get_attribute('checked'), 'checkbox stays unchecked');

$da->get_element_by_id('assign')->dispatch_event('click');
is($m->get('volume'), 75, 'native arithmetic assignment');
$a->update;
is(0 + $range->get_attribute('value'), 75, 'assignment updates range view');
$da->get_element_by_id('nested')->dispatch_event('click');
$da->get_element_by_id('array_assign')->dispatch_event('click');
is($m->get('info')->{name}, 'Second', 'native nested record assignment');
is($m->get('items')->[0]{name}, 'Two', 'native array assignment through alias');
$da->get_element_by_id('item_name')->dispatch_event('change', { value => 'Via input' });
is($m->get('items')->[0]{name}, 'Via input', 'indexed native data-value writes array member');
$da->get_element_by_id('array_assign')->dispatch_event('click');
ok($m->_test_is_dirty('info') && $m->_test_is_dirty('items'), 'nested writes dirty roots');
$a->update;
is($da->get_element_by_id('info')->get_inner_rml, 'Second', 'nested text view updated');
like($da->get_element_by_id('items')->get_inner_rml, qr/>Two</, 'nested array view updated');

$da->get_element_by_id($_)->dispatch_event('click') for qw(locked locked_child container huge);
is($m->get('title'), 'Locked', 'read-only scalar rejects assignment');
is($m->get('locked')->{name}, 'Locked child', 'read-only nested scalar rejects assignment');
is_deeply($m->get('info'), { name => 'Second' }, 'whole container cannot be assigned');
is($m->get('volume'), 75, 'unsafe integer write rejected');
$da->get_element_by_id('equal')->dispatch_event('click');
ok($m->_test_is_dirty('volume'), 'native successful equal assignment dirties root');
$a->update;

ok($m->set(info => { name => 'Replacement' }), 'Perl replaces writable record');
ok($m->set(items => [{ name => 'Replacement' }, { name => 'New' }]), 'Perl replaces writable array');
ok($m->set(title => 'Perl only'), 'Perl can replace read-only scalar');
ok($m->set(username => 'Perl'), 'Perl can replace writable scalar');
$a->update;
is($name->get_attribute('value'), 'Perl', 'Perl update reaches control');
$da->get_element_by_id('nested')->dispatch_event('click');
$da->get_element_by_id('array_assign')->dispatch_event('click');
is($m->get('info')->{name}, 'Second', 'record remains writable after replacement');
is($m->get('items')->[0]{name}, 'Two', 'array remains writable after replacement');
$name->dispatch_event('change', { value => 'Again' });
is($m->get('username'), 'Again', 'scalar remains writable after replacement');
$da->get_element_by_id('locked')->dispatch_event('click');
is($m->get('title'), 'Perl only', 'read-only permission survives Perl replacement');

$db->get_element_by_id('name')->dispatch_event('change', { value => 'Bad' });
$db->get_element_by_id('assign')->dispatch_event('click');
is($other->get('username'), 'Other', 'second context remains read-only');
is($other->get('volume'), 10, 'second context assignment rejected');
is($m->get('volume'), 75, 'other context cannot change first model');
$da->close;
$a->update;
$da = $a->load_document_from_string($rml);
$da->show;
$a->update;
$da->get_element_by_id('name')->dispatch_event('change', { value => 'Reloaded' });
is($m->get('username'), 'Reloaded', 'write permission survives document reload');
$a->close;
ok(!$m->is_valid && $other->is_valid, 'context lifetime unchanged');
RmlUi::shutdown();
ok(!$other->is_valid, 'shutdown expires model');

done_testing;
