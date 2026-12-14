use strict;
use warnings;
use utf8;
use Test::More;
use RmlUi;

RmlUi::initialize();
my $a = RmlUi::create_context('tree_a', 320, 240);
my $b = RmlUi::create_context('tree_b', 320, 240);
# These headless tests also run native text layout. Load the same bundled
# font as the window backend, without requiring a display.
RmlUi::_default_font($a);
RmlUi::_default_font($b);
my $source = {
    system => { cpu => 12, label => 'café', nums => [7, 8] },
    items => [{ name => 'Alpha' }, { name => 'Beta' }],
};
my $m = $a->create_data_model('status', $source);
my $other = $b->create_data_model('status', {
    system => { cpu => 99, label => 'Other', nums => [0] },
    items => [{ name => 'Independent' }],
});
is_deeply($m->get('system'), $source->{system}, 'nested round trip');
is_deeply($m->get('items'), $source->{items}, 'array round trip');
$source->{system}{cpu} = 42;
$source->{items}[0]{name} = 'not shared';
my $copy = $m->get('items');
$copy->[0]{name} = 'also not shared';
is($m->get('system')->{cpu}, 12, 'source hash is copied');
is($m->get('items')->[0]{name}, 'Alpha', 'source and result arrays are copies');

my $rml = <<'RML';
<rml><body data-model="status">
<div id="cpu">{{system.cpu}}</div>
<div id="label">{{system.label}}</div>
<div id="first">{{system.nums[0]}}</div>
<div id="count">{{items.size}}</div>
<div id="list"><div data-for="item : items">{{item.name}}</div></div>
</body></rml>
RML
my $da = $a->load_document_from_string($rml);
my $db = $b->load_document_from_string($rml);
$da->show;
$db->show;
$a->update;
$b->update;
my $cpu = $da->get_element_by_id('cpu');
my $label = $da->get_element_by_id('label');
my $first = $da->get_element_by_id('first');
my $count = $da->get_element_by_id('count');
my $list = $da->get_element_by_id('list');
is($cpu->get_inner_rml, '12', 'native hash lookup');
is($label->get_inner_rml, 'café', 'nested Unicode');
is($first->get_inner_rml, '7', 'native array index');
is($count->get_inner_rml, '2', 'native array size');
like($list->get_inner_rml, qr/>Alpha</, 'first native loop item');
like($list->get_inner_rml, qr/>Beta</, 'second native loop item');

ok(!$m->set(system => { nums => [7, 8], label => 'café', cpu => 12 }),
    'equal hash independent of key order');
ok(!$m->set(items => [{ name => 'Alpha' }, { name => 'Beta' }]), 'equal array');
ok(!$m->_test_is_dirty('system') && !$m->_test_is_dirty('items'), 'equal trees remain clean');
ok($m->set(system => { cpu => 24, label => 'Done', nums => [9] }), 'replace record');
ok($m->_test_is_dirty('system') && !$m->_test_is_dirty('items'), 'only changed root dirty');
ok($m->set(items => [{ name => 'Gamma' }, { name => 'Delta' }, { name => 'Epsilon' }]),
    'grow array');
is($cpu->get_inner_rml, '12', 'no implicit update');
$a->update;
is($cpu->get_inner_rml, '24', 'updated member');
is($label->get_inner_rml, 'Done', 'updated string');
is($first->get_inner_rml, '9', 'updated nested array');
is($count->get_inner_rml, '3', 'grown array size');
for my $name (qw(Gamma Delta Epsilon)) {
    like($list->get_inner_rml, qr/>$name</, 'loop item after replacement');
}
unlike($list->get_inner_rml, qr/>Alpha</, 'old loop text gone');
ok($m->set(items => [{ name => 'Only' }]), 'shrink array');
$a->update;
is($count->get_inner_rml, '1', 'shrunk array size');
like($list->get_inner_rml, qr/>Only</, 'remaining row updated');
unlike($list->get_inner_rml, qr/>(?:Delta|Epsilon)</, 'extra rows removed');
ok($m->set(items => []), 'empty array');
$a->update;
is($count->get_inner_rml, '0', 'empty array size');
unlike($list->get_inner_rml, qr/>Only</, 'all loop rows removed');
ok($m->set(items => [{ name => 'Return' }]), 'regrow array');
$a->update;
like($list->get_inner_rml, qr/>Return</, 'row recreated');
is($db->get_element_by_id('cpu')->get_inner_rml, '99', 'second context unaffected');
is($other->get('items')->[0]{name}, 'Independent', 'second model independent');

my $cycle = [];
push @$cycle, $cycle;
ok(!eval { $m->set(items => $cycle); 1 }, 'array cycle rejected');
@$cycle = ();
my $hcycle = {};
$hcycle->{self} = $hcycle;
ok(!eval { $m->set(system => $hcycle); 1 }, 'hash cycle rejected');
delete $hcycle->{self};
my $depth = 1;
$depth = [$depth] for 1..34;
ok(!eval { $m->set(items => $depth); 1 }, 'excessive depth rejected');
my @sparse;
$sparse[3] = 'gap';
my $blessed = bless {}, 'Local::ModelObject';
for my $bad ([undef], [sub {}], [\@sparse], [$blessed], [{ 'bad.key' => 1 }]) {
    ok(!eval { $m->set(items => $bad); 1 }, 'invalid nested input rejected');
}
ok(!eval { $m->set(items => {}); 1 }, 'root array cannot become a hash');
ok(!eval { $m->set(system => 1); 1 }, 'root hash cannot become a scalar');
is_deeply($m->get('items'), [{ name => 'Return' }], 'failed replacements leave old data');
ok(!$m->_test_is_dirty('items'), 'failed replacements leave dirty state unchanged');
my $shared = { name => 'Shared' };
ok($m->set(items => [$shared, $shared]), 'acyclic shared reference allowed');
my $result = $m->get('items');
$result->[0]{name} = 'Changed';
is($result->[1]{name}, 'Shared', 'shared references copied independently');

# Repeated replacement while the document still owns native views.
for my $i (1..25) {
    my @rows = map { { name => "row$_" } } 1..($i % 6);
    $m->set(items => \@rows);
    $a->update;
    is($count->get_inner_rml, scalar @rows, "replacement $i");
}
$da->close;
$a->update;
my $reload = $a->load_document_from_string($rml);
$reload->show;
$a->update;
is($reload->get_element_by_id('count')->get_inner_rml, '1', 'model survives document reload');
undef $m;
$a->close;
ok($other->is_valid, 'closing context leaves other model live');
RmlUi::shutdown();
ok(!$other->is_valid, 'shutdown invalidates nested model');
is(system($^X, '-Mblib', '-MRmlUi', '-e',
    'RmlUi::initialize(); our $c=RmlUi::create_context("end",100,100); RmlUi::_default_font($c); our $m=$c->create_data_model("status",{items=>[{name=>"Ready"}]}); our $d=$c->load_document_from_string(q{<rml><body data-model="status"><div data-for="item : items">{{item.name}}</div></body></rml>}); $c->update;'), 0,
    'END teardown with native structural views');
done_testing;
