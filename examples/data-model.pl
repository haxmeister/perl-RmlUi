#!/usr/bin/env perl
use strict;
use warnings;
use RmlUi::Application;

my $app = RmlUi::Application->new(
    title => 'Native data models', width => 480, height => 360,
);
my $context = $app->context;
my $model = $context->create_data_model('tasks', {
    message => 'Choose an item or add your own.',
    draft => '',
    items => [{ name => 'Read a book' }, { name => 'Take a walk' }],
}, { writable => ['draft'] });

# RML can call these names but cannot run arbitrary Perl.
$model->bind_event_callback(select_item => sub {
    my ($event, $name) = @_;
    RmlUi::defer(sub { $model->set(message => "Selected: $name") });
});
$model->bind_event_callback(add_item => sub {
    RmlUi::defer(sub {
        my $name = $model->get('draft');
        return unless length $name;
        my $items = $model->get('items');
        push @$items, { name => $name };
        $model->set(items => $items);
        $model->set(draft => '');
        $model->set(message => 'Item added.');
    });
});
$model->bind_event_callback(quit => sub {
    RmlUi::defer(sub { $app->quit });
});

my $doc = $app->load_document_from_string(<<'RML');
<rml><head><style>
body { background-color: #17243a; color: white; padding: 20px; font-size: 18px; }
h1, .row, .message, .actions { display: block; margin-bottom: 12px; }
h1 { font-size: 24px; }
button { display: inline-block; padding: 8px; background-color: #356ab3; }
button:hover { background-color: #548ed8; }
input { width: 240px; padding: 8px; background-color: #ffffff; color: #17243a; }
.list { display: block; height: 100px; overflow-y: auto; }
</style></head><body data-model="tasks">
<h1>My list ({{items.size}} items)</h1>
<div class="message">{{message}}</div>
<div class="list">
    <div class="row" data-for="item : items">
        <button data-event-click="select_item(item.name)">{{item.name}}</button>
    </div>
</div>
<div class="actions">
    <input type="text" data-value="draft"/>
    <button data-event-click="add_item()">Add</button>
</div>
<button data-event-click="quit()">Close</button>
</body></rml>
RML

$doc->show;
$app->run;
