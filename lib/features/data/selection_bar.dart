import 'dart:math' as math;

import 'package:eme_data_app/core/ph.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/values.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../record/field_inputs.dart';
import 'columns.dart';

/// Most records "Select All" will take (the search engine's result window).
const _selectAllLimit = 10000;

/// Actions for the selected records: Selected (x), Edit and Add To menus.
class SelectionBar extends ConsumerStatefulWidget {
  const SelectionBar({super.key, required this.moduleId});
  final String moduleId;

  @override
  ConsumerState<SelectionBar> createState() => _SelectionBarState();
}

class _SelectionBarState extends ConsumerState<SelectionBar> {
  /// Progress text while an action runs; the menus are hidden meanwhile.
  String? _busy;

  String get moduleId => widget.moduleId;
  ModuleViewController get _ctrl =>
      ref.read(moduleViewProvider(moduleId).notifier);

  Future<void> _selectAll() async {
    final total = ref.read(searchResultsProvider(moduleId)).value?.total ?? 0;
    if (total == 0) return;
    setState(() => _busy = 'Selecting…');
    try {
      final query = ref.read(moduleViewProvider(moduleId)).query;
      final res = await ref
          .read(repositoryProvider)
          .search(
            moduleId,
            query.copyWith(
              page: 1,
              hitsPerPage: math.min(total, _selectAllLimit),
            ),
            thumbnails: false,
          );
      // Drop the result if the search changed while we were waiting.
      if (!mounted || ref.read(moduleViewProvider(moduleId)).query != query) {
        return;
      }
      _ctrl.setSelected({for (final h in res.hits) h.id});
      if (total > _selectAllLimit) {
        showMessage(context, 'Selected the first $_selectAllLimit records');
      }
    } catch (e) {
      if (mounted) showMessage(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _selectPage() {
    final hits =
        ref.read(searchResultsProvider(moduleId)).value?.hits ?? const [];
    _ctrl.setSelected({for (final h in hits) h.id});
  }

  /// Runs [action] on every id, then refreshes. Failed ids stay selected.
  Future<void> _forEach(
    Set<String> ids,
    String verb,
    Future<void> Function(EmeRepository repo, String id) action,
  ) async {
    final repo = ref.read(repositoryProvider);
    final ctrl = _ctrl;
    final failed = <String>{};
    Object? error;
    var done = 0;
    for (final id in ids) {
      if (!mounted) return;
      setState(() => _busy = '$verb ${++done} of ${ids.length}…');
      try {
        await action(repo, id);
        ref.invalidate(recordProvider((type: moduleId, id: id)));
      } catch (e) {
        failed.add(id);
        error = e;
      }
    }
    if (!mounted) return;
    setState(() => _busy = null);
    showMessage(
      context,
      failed.isEmpty
          ? '$verb ${ids.length} done'
          : '${failed.length} of ${ids.length} failed: $error',
      error: failed.isNotEmpty,
    );
    ref.invalidate(searchResultsProvider(moduleId));
    ctrl.setSelected(failed);
  }

  /// Appends [values] to a list field of each id, keeping what is there.
  Future<void> _link(
    Set<String> ids,
    FieldDef field,
    List<String> values,
  ) => _forEach(ids, 'Updating', (repo, id) async {
    final current = (await repo.load(moduleId, id))[field.id];
    // Categories are always many-valued, whatever the field definition says.
    final multi =
        field.isMulti ||
        current is List ||
        field.isCategory ||
        field.id == 'searchcategory';
    await repo.save(moduleId, id, {
      field.id: multi
          ? {...valueIds(current), ...values}.toList()
          : values.last,
    });
  });

  Future<void> _delete(Set<String> ids) async {
    final ok = await confirm(
      context,
      title: 'Delete ${_records(ids.length)}?',
      message: 'This cannot be undone.',
    );
    if (!ok || !mounted) return;
    await _forEach(ids, 'Deleting', (repo, id) {
      return repo.deleteRecord(moduleId, id);
    });
  }

  Future<void> _bulkEdit(Set<String> ids, List<FieldDef> fields) async {
    final payload = await showDialog<Json>(
      context: context,
      builder: (_) => _BulkEditDialog(count: ids.length, fields: fields),
    );
    if (payload == null || !mounted) return;
    await _forEach(ids, 'Updating', (repo, id) async {
      await repo.save(moduleId, id, payload);
    });
  }

  Future<void> _assignCategories(Set<String> ids, FieldDef field) async {
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PickerDialog(
        title: 'Assign categories to ${_records(ids.length)}',
        listId: field.id == 'category' ? 'category' : field.listId,
        multiple: true,
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    await _link(ids, field, picked);
  }

  Future<void> _addTo(Set<String> ids, FieldDef field, String name) async {
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PickerDialog(
        title: 'Add ${_records(ids.length)} to $name',
        listId: field.listId,
        multiple: false,
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    await _link(ids, field, picked);
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(
      moduleViewProvider(moduleId).select((s) => s.selected),
    );
    final fields = ref.watch(fieldsProvider(moduleId)).value ?? const [];
    final modules = ref.watch(entityModulesProvider).value ?? const [];
    final s = context.scheme;

    final categoryField =
        fields.where((f) => f.id == 'searchcategory').firstOrNull ??
        fields.where((f) => f.id == 'category').firstOrNull;

    // Relations: list fields of this module that point at another entity.
    final relations = <(FieldDef, ModuleInfo)>[
      for (final f in fields)
        if (f.isList && f.editable && !f.internal && f.id != 'searchcategory')
          for (final m in modules)
            if (m.id == f.listId && m.id != 'asset') (f, m),
    ];

    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: context.colors.accentSoft,
      child: Row(
        children: [
          _Menu(
            icon: Ph.checkSquare,
            label: 'Selected (${selected.length})',
            enabled: _busy == null,
            items: [
              ('Select All', _selectAll),
              ('Select Only This Page', _selectPage),
              ('Select None', () => _ctrl.setSelected({})),
            ],
          ),
          if (_busy != null) ...[
            const SizedBox(width: 12),
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: s.primary,
              ),
            ),
            const SizedBox(width: 8),
            Text(_busy!, style: const TextStyle(fontSize: 13)),
          ] else ...[
            _Menu(
              label: 'Edit',
              items: [
                (
                  'Bulk Edit ${_records(selected.length)}',
                  () => _bulkEdit(selected, fields),
                ),
                (
                  'Delete ${_records(selected.length)}',
                  () => _delete(selected),
                ),
                if (categoryField != null)
                  (
                    'Assign Categories',
                    () => _assignCategories(selected, categoryField),
                  ),
              ],
            ),
            if (relations.isNotEmpty)
              _Menu(
                label: 'Add To',
                items: [
                  for (final (f, m) in relations)
                    (
                      // Name the field too when two point at the same entity.
                      relations.where((r) => r.$2.id == m.id).length > 1
                          ? '${m.name()} (${f.label()})'
                          : m.name(),
                      () => _addTo(selected, f, m.name()),
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

String _records(int n) => '$n ${n == 1 ? 'Record' : 'Records'}';

class _Menu extends StatelessWidget {
  const _Menu({
    required this.label,
    required this.items,
    this.icon,
    this.enabled = true,
  });
  final String label;
  final List<(String, VoidCallback)> items;
  final IconData? icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<VoidCallback>(
      tooltip: '',
      enabled: enabled,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 420, minWidth: 200),
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        for (final (text, run) in items)
          PopupMenuItem(value: run, child: Text(text)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: context.scheme.primary),
              const SizedBox(width: 8),
            ],
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }
}

/// Pick the fields to change; only those are written to every selected record.
class _BulkEditDialog extends StatefulWidget {
  const _BulkEditDialog({required this.count, required this.fields});
  final int count;
  final List<FieldDef> fields;

  @override
  State<_BulkEditDialog> createState() => _BulkEditDialogState();
}

class _BulkEditDialogState extends State<_BulkEditDialog> {
  final _values = <String, FieldValue>{};

  @override
  Widget build(BuildContext context) {
    final available = widget.fields
        .where(
          (f) =>
              f.editable &&
              !f.internal &&
              !f.isComplex &&
              !f.isAssetRef &&
              !f.isCategory &&
              !systemFields.contains(f.id) &&
              !_values.containsKey(f.id),
        )
        .toList();
    final changed = _values.values.where((v) => v.dirty).toList();
    return AlertDialog(
      title: Text('Bulk Edit ${_records(widget.count)}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final v in _values.values.toList())
                Padding(
                  key: ValueKey(v.field.id),
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: FieldInput(
                          value: v,
                          onChanged: () => setState(() => v.dirty = true),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove field',
                        icon: const Icon(Ph.x, size: 16),
                        onPressed: () =>
                            setState(() => _values.remove(v.field.id)),
                      ),
                    ],
                  ),
                ),
              DropdownMenu<FieldDef>(
                key: ValueKey(_values.length),
                width: 520,
                menuHeight: 320,
                enableFilter: true,
                requestFocusOnTap: true,
                hintText: 'Add a field to change…',
                dropdownMenuEntries: [
                  for (final f in available)
                    DropdownMenuEntry(value: f, label: f.label()),
                ],
                onSelected: (f) {
                  if (f == null) return;
                  setState(() => _values[f.id] = FieldValue(f, null));
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: changed.isEmpty
              ? null
              : () => Navigator.pop<Json>(context, {
                  for (final v in changed) ...v.toPayload(),
                }),
          child: Text('Update ${_records(widget.count)}'),
        ),
      ],
    );
  }
}

/// Searchable list of records from [listId]; returns the picked ids.
class _PickerDialog extends ConsumerStatefulWidget {
  const _PickerDialog({
    required this.title,
    required this.listId,
    required this.multiple,
  });
  final String title;
  final String listId;
  final bool multiple;

  @override
  ConsumerState<_PickerDialog> createState() => _PickerDialogState();
}

class _PickerDialogState extends ConsumerState<_PickerDialog> {
  final _picked = <String>{};
  var _filter = '';

  @override
  Widget build(BuildContext context) {
    // Folders come from the category tree, everything else from its list.
    final AsyncValue<List<(String, String)>> options =
        widget.listId == 'category'
        ? ref
              .watch(categoryTreeProvider)
              .whenData(
                (root) => [
                  for (final n in root.flatten())
                    (n.id, n.path.isEmpty ? n.name : n.path),
                ],
              )
        : ref
              .watch(listOptionsProvider(widget.listId))
              .whenData(
                (list) => [
                  for (final o in list)
                    (
                      o.id,
                      localized(o['name']).isNotEmpty
                          ? localized(o['name'])
                          : o.id,
                    ),
                ],
              );
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _filter = v.toLowerCase()),
              decoration: const InputDecoration(
                hintText: 'Filter',
                prefixIcon: Icon(Ph.magnifyingGlass, size: 14),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: options.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                error: (e, _) => ErrorState(error: e),
                data: (all) {
                  final list = all
                      .where((o) => o.$2.toLowerCase().contains(_filter))
                      .toList();
                  if (list.isEmpty) {
                    return const Center(child: Text('Nothing to choose'));
                  }
                  return Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final (id, name) = list[i];
                        if (!widget.multiple) {
                          return ListTile(
                            dense: true,
                            title: Text(name),
                            onTap: () => Navigator.pop(context, [id]),
                          );
                        }
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(name),
                          value: _picked.contains(id),
                          onChanged: (on) => setState(
                            () => on == true
                                ? _picked.add(id)
                                : _picked.remove(id),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (widget.multiple)
          FilledButton(
            onPressed: _picked.isEmpty
                ? null
                : () => Navigator.pop(context, _picked.toList()),
            child: const Text('Assign'),
          ),
      ],
    );
  }
}
