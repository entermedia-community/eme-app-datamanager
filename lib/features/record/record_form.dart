import 'package:eme_data_app/core/ph.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/values.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../data/columns.dart';
import 'field_inputs.dart';

/// Fields shown first in the form, matching EME's default entity layout.
const recordFormPriority = [
  'name',
  'assettitle',
  'displayname',
  'headline',
  'longcaption',
  'alternatetext',
  'keywords',
  'searchcategory',
  'entity_date',
  'editstatus',
];

/// Editable fields of a record, in form order. With no field definitions
/// available, offers plain text editing of the keys the record has.
List<FieldDef> editableRecordFields(List<FieldDef> defs, Json record) {
  if (defs.isEmpty) {
    final keys = {
      'name',
      ...record.keys,
    }.where((k) => !systemFields.contains(k) && !k.startsWith('_'));
    return [
      for (final k in keys) FieldDef({'id': k, 'name': k}),
    ];
  }
  final list = defs
      .where(
        (f) =>
            f.editable &&
            !f.internal &&
            !f.isComplex &&
            !f.isAssetRef &&
            !f.isCategory,
      )
      .toList();
  int rank(FieldDef f) {
    final i = recordFormPriority.indexOf(f.id);
    return i < 0 ? 100 : i;
  }

  list.sort((a, b) => rank(a).compareTo(rank(b)));
  return list;
}

/// Inline editor for one record: field inputs grouped into sections by the
/// module's configured views (same mechanism as the details panel), with a
/// Save/Cancel bar. Falls back to a flat priority-sorted form when the module
/// has no views. Saves through the repository and invalidates the record and
/// search providers; [onSaved]/[onCancel] let the host leave edit mode.
class RecordForm extends ConsumerStatefulWidget {
  const RecordForm({
    super.key,
    required this.moduleId,
    this.recordId,
    required this.record,
    this.onSaved,
    required this.onCancel,
  });

  final String moduleId;
  final String? recordId;
  final Json record;

  /// Called after a successful save with the record id (new id on create).
  final void Function(String id)? onSaved;
  final VoidCallback onCancel;

  @override
  ConsumerState<RecordForm> createState() => _RecordFormState();
}

class _RecordFormState extends ConsumerState<RecordForm> {
  final _values = <String, FieldValue>{};
  var _saving = false;
  String? _error;

  FieldValue _value(FieldDef f) =>
      _values.putIfAbsent(f.id, () => FieldValue(f, widget.record[f.id]));

  /// View field that is not editable: shown as a muted label/value pair.
  Widget _readOnly(FieldDef f) {
    final v = widget.record[f.id];
    if (f.id == 'height' && widget.record['width'] != null) {
      return const SizedBox.shrink();
    }
    final text = f.id == 'filesize'
        ? formatBytes(v)
        : f.id == 'width' && widget.record['height'] != null
        ? '$v × ${widget.record['height']} px'
        : displayValue(v);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(
            f.label(),
            style: TextStyle(
              color: context.colors.muted,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            text,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: context.colors.muted,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _save() async {
    final payload = <String, Object?>{};
    for (final v in _values.values) {
      if (widget.recordId == null ? true : v.dirty) {
        payload.addAll(v.toPayload());
      }
    }
    payload.removeWhere(
      (k, val) =>
          widget.recordId == null &&
          (val == '' || (val is List && val.isEmpty)),
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(repositoryProvider);
      final id = await repo.save(widget.moduleId, widget.recordId, payload);
      ref.invalidate(searchResultsProvider(widget.moduleId));
      ref.invalidate(recordProvider((type: widget.moduleId, id: id)));
      if (!mounted) return;
      widget.onSaved?.call(id);
      showMessage(context, widget.recordId == null ? 'Created' : 'Saved');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final defsAsync = ref.watch(fieldsProvider(widget.moduleId));
    final sectionsAsync = widget.recordId == null
        ? const AsyncData<List<ViewSection>>([])
        : ref.watch(viewSectionsProvider(widget.moduleId));

    Widget body;
    if ((defsAsync.isLoading && !defsAsync.hasValue) ||
        (sectionsAsync.isLoading && !sectionsAsync.hasValue)) {
      body = const Center(child: CircularProgressIndicator(strokeWidth: 2));
    } else {
      final editable = editableRecordFields(
        defsAsync.value ?? const [],
        widget.record,
      );
      final byId = {for (final f in editable) f.id: f};
      final sections = <(String, List<(FieldDef, bool)>)>[];
      final used = <String>{};
      for (final s in sectionsAsync.value ?? const <ViewSection>[]) {
        final fields = <(FieldDef, bool)>[];
        for (final f in s.fields) {
          if (!used.add(f.id)) continue;
          final e = byId[f.id];
          fields.add(e != null ? (e, true) : (f, false));
        }
        if (fields.isNotEmpty) sections.add((s.view.name, fields));
      }
      if (sections.isEmpty) {
        sections.add(('Details', [for (final f in editable) (f, true)]));
      }
      body = ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final (title, fields) in sections)
            Padding(
              padding: const EdgeInsets.only(bottom: 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  for (var i = 0; i < fields.length; i++) ...[
                    if (i > 0) const SizedBox(height: 20),
                    if (fields[i].$2)
                      FieldInput(
                        value: _value(fields[i].$1),
                        onChanged: () => setState(() {}),
                      )
                    else
                      _readOnly(fields[i].$1),
                  ],
                ],
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        Expanded(child: body),
        Container(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: context.scheme.outlineVariant),
            ),
          ),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Ph.floppyDisk, size: 14),
                label: Text(widget.recordId == null ? 'Create' : 'Save'),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _saving ? null : widget.onCancel,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 16),
              if (_error != null)
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(color: context.scheme.error),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
