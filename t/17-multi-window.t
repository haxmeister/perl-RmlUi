use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use RmlUi;

ok(!eval { RmlUi::create_window('second'); 1 }, 'requires native runtime');
RmlUi::initialize();
ok(!eval { RmlUi::create_window('second'); 1 }, 'reject headless runtime');
RmlUi::shutdown();

subtest 'independent native windows' => sub {
    plan skip_all => 'set RMLUI_TEST_WINDOW=1 for multiple native windows'
        unless $ENV{RMLUI_TEST_WINDOW};

    my $dir = tempdir(CLEANUP => 1);
    my $svg = File::Spec->catfile($dir, 'icon.svg');
    my $rml = File::Spec->catfile($dir, 'shared.rml');
    open my $fh, '>', $svg or die $!;
    print {$fh} '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="red"/></svg>';
    close $fh or die $!;
    open $fh, '>', $rml or die $!;
    print {$fh} <<'RML';
<rml><head><style>
svg, .icon { display: block; width: 32px; height: 32px; }
.icon { decorator: svg(icon.svg crop-to-content); }
</style></head><body>
<div id="text">Shared font resources</div>
<svg src="icon.svg"/>
<svg width="32" height="32"><rect width="32" height="32" fill="blue"/></svg>
<div class="icon"/>
</body></rml>
RML
    close $fh or die $!;

    my $a = RmlUi::open_window(title => 'First', width => 320, height => 240);
    my $wa = $a->window;
    my $b = RmlUi::create_window('second', title => 'Second', width => 240, height => 200);
    my $wb = $b->window;
    ok($a->is_valid && $b->is_valid, 'two live contexts');
    ok($wa->is_valid && $wb->is_valid, 'two live windows');
    is($a->name, 'main', 'first context name');
    is($b->name, 'second', 'second context name');
    ok(!eval { RmlUi::create_window('second'); 1 }, 'reject duplicate context');
    my ($na, $nb) = ($wa->native_handle, $wb->native_handle);
    if ($na->{platform} eq 'x11') {
        isnt($na->{window}, $nb->{window}, 'distinct native X11 window IDs');
    }

    my $da = $a->load_document($rml);
    my $db = $b->load_document($rml);
    ok($da && $db, 'load same SVG assets and fonts in both windows');
    $da->show;
    $db->show;
    for (1 .. 3) {
        ok($a->process_events(0), 'central event pump');
        ok($a->update && $a->render, 'first renderer');
        ok($b->update && $b->render, 'second renderer');
    }
    $wb->hide;
    ok(!$wb->is_visible && $wa->is_visible, 'independent visibility');
    $wb->show;
    my @a_before = $a->dimensions;
    my @b_before = $b->dimensions;
    $wb->set_size(280, 220);
    # Poll from the first window only. A resize event for the second
    # must reach its own context without touching the first.
    my $changed = 0;
    for (1 .. 100) {
        $a->process_events(10);
        my @now = $b->dimensions;
        if ($now[0] != $b_before[0] || $now[1] != $b_before[1]) {
            $changed = 1;
            last;
        }
        select undef, undef, undef, 0.01;
    }
    ok($changed, 'second context received its resize through first event pump');
    is_deeply([$a->dimensions], \@a_before, 'first context size unchanged');

    # Closing the first window releases shared font resources and its
    # SVG resources while the second renderer is still live.
    $da->get_element_by_id('text')->add_event_listener(click => sub {
        RmlUi::defer(sub { $wa->close });
    });
    $da->get_element_by_id('text')->dispatch_event('click');
    ok(!$wa->is_valid && !$a->is_valid && !$da->is_valid, 'deferred close expires first handles');
    ok($wb->is_valid && $b->is_valid && $db->is_valid, 'second window survives');
    ok($b->update && $b->render, 'second renders after shared resource release');

    for (1 .. 3) {
        my $c = RmlUi::create_window('temporary', width => 180, height => 120, hidden => 1);
        my $wc = $c->window;
        my $dc = $c->load_document($rml);
        $dc->show;
        ok($c->update && $c->render, 'temporary window renders');
        $wc->close;
        ok(!$wc->is_valid && !$c->is_valid, 'temporary handles expire');
        ok($b->update && $b->render, 'surviving renderer still works');
    }
    $wb->close;
    ok(!RmlUi::is_initialized(), 'last window shuts down runtime');
    ok(!$wb->is_valid && !$b->is_valid, 'last window handles expire');

    my $next = RmlUi::open_window(width => 200, height => 140);
    my $extra = RmlUi::create_window('second', width => 200, height => 140);
    ok(!$wa->is_valid && !$wb->is_valid, 'old window handles stay stale');
    ok($next->is_valid && $extra->is_valid, 'runtime restarted');
    RmlUi::shutdown();
    ok(!$next->is_valid && !$extra->is_valid, 'shutdown with two live windows');
    done_testing;
};
done_testing;
