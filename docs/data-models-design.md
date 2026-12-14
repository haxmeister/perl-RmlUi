# Native data models: proposed Perl API

Status: implementation checkpoints and sanitizer CI passed on the development branch. Preparing the 0.07 release; not yet published.

## Goal

Let Perl applications use RmlUi's own data binding. An application supplies
values and actions; RML describes how they appear. Keep RmlUi independent
of PXDE, SDL3-specific behavior and any event loop.

## First checkpoint: read-only scalar data

Proposed Perl interface:

    my $model = $context->create_data_model('status', {
        message => 'Ready',
        progress => 0,
    });

    # Load a document after creating its models.
    $model->set(progress => 42);
    $context->update;
    $context->render;

    my $value = $model->get('progress');

Example RML:

    <body data-model="status">
        <div>{{message}}</div>
        <div>{{progress}}%</div>
        <div class="fill" data-style-width="progress + '%'"></div>
        <div data-if="progress >= 100">Complete</div>
    </body>

No special widget classes, markup parser, Perl code in RML, or new
expression language. Existing applications without models are unchanged.

Use a fixed set of named variables declared before loading documents.
Reject unknown keys, duplicate model names and unsupported values.
A set operation copies the value and marks its root dirty only when
the value changes. No implicit context update, render, event pump or
native window switch for get/set.
Initially use read-only native variables: Perl can change them, but
RML cannot assign to them. Define supported scalar conversion precisely
before implementation; distinguish numeric values from strings using
Perl scalar flags rather than guessing from string contents. Test Unicode,
numeric strings, zero, empty strings, integers, floating-point numbers,
and rejected references/nonfinite values. Do not silently round large
integers. Decide undef and boolean semantics explicitly.

## Scalar checkpoint decisions

Use native strings, signed and unsigned integers, doubles and native
booleans where the Perl version exposes them. String flags win over
numeric flags, except for native booleans. Undef, magic, references,
NUL text and nonfinite numbers are rejected. Restrict integers to the
safe double range (+/- 9007199254740991), because upstream expression
arithmetic and numeric comparison convert to double. Use strings for
larger exact values. Fractional numbers use native double precision;
upstream text formatting can round them for display. Names use ASCII
letters, digits and underscores, starting with a letter; variable names
must also avoid upstream reserved names. Set returns whether the value
changed. All keys are fixed. No public model removal yet.

## Native implementation options

The upstream 6.3 headers provide Context::CreateDataModel,
DataModelConstructor::BindFunc, BindCustomDataVariable, BindEventCallback,
DataModelHandle::DirtyVariable, and Context::RemoveDataModel.

Start with BindFunc using a getter that copies a native-owned Variant
and no setter. BindFunc avoids exposing pointers into Perl scalar storage.
No Perl callback runs during a scalar getter. The model owns its values
until the native context is destroyed. Use a stable native storage address. In the scalar checkpoint the
getter captures a pointer to a value in a fixed, node-based map;
no keys are added or removed after binding.

## Structural checkpoint

RmlUi 6.3 DataModel::GetVariable walks the root and child addresses on
each lookup. DataViewFor stores paths and indices, not child pointers.
Its structural update adds or removes elements as array length changes.

Keep each root node at a stable address. Bind scalar roots with BindFunc
and hash/array roots with BindCustomDataVariable. Three native definitions
provide scalar reads, struct child lookup, and array child lookup/size.
Child addresses are valid for a native lookup only. All model access
stays outside native callbacks, so a tree cannot change during traversal.

Copy and validate before replacing the root contents. Compare complete
trees before dirtying the root. The root kind and root keys cannot change.
Nested fields may change, but applications must keep fields used by RML
consistent. No borrowed Perl SVs are retained. Reject cycles, sparse
arrays, objects, magic and invalid keys; limit depth to 32 below the
root and nodes to 100,000 per operation. Shared input references are
copied by value. Get returns a deep copy. Dynamic records do not expose
native member reflection, which has no instance pointer.

See Source/Core/DataModel.cpp and Source/Core/DataViewDefault.cpp in
RmlUi 6.3 for the address and structural-view implementation.

## Named event checkpoint

Use model->bind_event_callback(name => sub { ... }) before loading RML.
The callback takes an RmlUi::Event followed by copied expression
arguments. Register a name once; do not reuse a root variable name.
Native BindEventCallback captures only a token and context identity.
Perl closures stay in the existing listener registry. Context close
queues their tokens for release after native teardown; shutdown clears
the registry after native shutdown. No Perl refcounts are changed
inside native model destruction.

Share the existing event snapshot and exception boundary. While a
named callback runs, only active event methods and non-mutating
handle validity checks are supported. Defer model, DOM, context and
window operations using RmlUi::defer. Callback exceptions propagate
after dispatch returns, and discard the deferred queue.

## Ownership and error handling

Use the existing XS runtime ownership and checked-handle machinery.
A model belongs to one context generation and has its own identity.
A stale wrapper must fail safely after model removal, window close,
context replacement or shutdown, even if names are reused.
Dropping a wrapper does not remove a model needed by a document.

The native model must be destroyed before its backing values and any
getter/event closures are released. Check every context destruction
path, including last-window shutdown, explicit headless context removal,
error cleanup and END handling. Keep storage alive through native
teardown. Follow existing interpreter/thread restrictions and callback
reentrancy guards. Do not croak across live C++ RAII objects.
Initially omit explicit model removal from the public API; context
ownership is enough and avoids unloading a model under a live document.

## Implemented checkpoints

1. Read-only scalar models and headless tests.
2. Nested records and arrays, including native data-for views; updates
   use a dirty root name, not arbitrary dirty leaf paths.
3. Named action callbacks with copied argument values and existing
   deferred callback-error handling. RML calls only registered actions;
   it does not evaluate Perl. Native callbacks must not allow recursive
   updates, context destruction or a window switch. Applications defer
   UI mutations until the outer native call returns.
4. Explicit writable values for native form bindings, separate from
   read-only data. Specify how changes are observed by Perl.
5. Multi-context integration examples. Applications own any shared
   data store and distribute changes to each context; RmlUi itself
   should not depend on PXDE or choose a provider architecture.

## Native multi-window checkpoint

Use the same model and action names in two native windows. Change
scalar and array roots independently, update and render each context,
and send SDL key events through the shared event pump. Verify that
only the intended model receives its action. Defer model updates and
window closure until the native event returns. Check that closing a
window releases its closures and invalidates only its handles, that
reusing a context name does not revive old handles, and that the last
window and explicit runtime shutdown release all remaining models.

The graphical test is opt-in through RMLUI_TEST_WINDOW=1, like the
existing window tests. No new public API is needed.

## Writable checkpoint

An optional third argument to create_data_model is an options hash:
{ writable => [qw(username settings)] }. Validate all names before
creating the native model. Default is read-only. Permission applies
to the listed root's scalar descendants and survives Perl replacement.
Use the existing custom VariableDefinition setter for writable roots
and leaves, not a BindFunc setter (its void return cannot reject a write).
Native writes copy validated scalar variants, never execute Perl, and
return false for unsupported values or container assignments. Preserve
native control types and normalize numeric types as for Perl scalars.
Upstream DataControllerValue and DataExpressionInterface mark the root
dirty after successful Set; success includes equal assignments. Do not
add a separate change event system. Read values after native dispatch;
use defer from callbacks. The upstream 6.3 assignment parser does not
accept bracket indices on the left side; use a data alias or data-for
iterator for event assignments to array members. DataControllerValue
resolves indexed addresses directly. Keep tests for both native paths.

## Sanitizer checkpoint

A separate Linux CI job builds the XS code and native window adapter
with Clang AddressSanitizer and UndefinedBehaviorSanitizer. It verifies
that both kinds of instrumentation are present, then runs the headless
regression suite and the native multi-window and data model tests under
Xvfb. Errors are fatal. The normal platform matrix is unchanged.

The installed Alien libraries and Perl itself are not instrumented by
this job. LeakSanitizer is disabled because a normal Perl executable and
its dependencies may retain allocations at exit. This job checks
instrumented memory accesses and undefined behavior; it does not prove
the absence of leaks or errors inside uninstrumented libraries.

## Final review

Use the same Unicode scalar validation for Perl values and native
writes. Text interpolation calls ElementText::SetText upstream; data-rml
calls SetInnerRML and must only receive trusted markup. On a Perl with
32-bit integers, use an exact NV when a stored integer would otherwise
truncate. The normal CI matrix does not exercise a 32-bit Perl build.

## Acceptance tests

- Native text, conditional and style binding update from a scalar.
- Changes are not visible until the normal context update.
- Repeated equal values do not mark the variable dirty again.
- Two models and two contexts with the same model name are independent.
- New documents can attach to an existing model; document reload does
  not destroy the model.
- Dropped wrapper, duplicate name, invalid input, stale/forged handle,
  context name reuse and shutdown/reinitialize.
- Headless backend first; native multi-window tests and ASan lifecycle
  tests before release. Keep existing Linux, BSD and Windows CI intact.

## PXDE integration (not part of RmlUi)

PXDE can later provide a model with system, clock, windows and application
data. A theme only uses standard RML bindings and RCSS. A Perl provider
publishes plain values to PXDE, which fans out changes to each active
context. Visual themes never load executable provider code automatically.
Keep the existing experimental widgets working until a native-model
replacement has been tested. Do not finalize a provider package format
before a small end-to-end example works.

## References

- https://github.com/mikke89/RmlUi/blob/6.3/Include/RmlUi/Core/DataModelHandle.h
- https://github.com/mikke89/RmlUi/blob/6.3/Include/RmlUi/Core/DataVariable.h
- https://github.com/mikke89/RmlUi/blob/6.3/Include/RmlUi/Core/Context.h
- https://mikke89.github.io/RmlUiDoc/pages/data_bindings/model.html
- https://mikke89.github.io/RmlUiDoc/pages/data_bindings/views_and_controllers.html
