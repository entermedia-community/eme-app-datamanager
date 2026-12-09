import 'package:eme_data_app/core/ph.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/values.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../data/columns.dart';
import '../data/views/grid_view.dart';
import '../upload/upload_panel.dart';
import '../upload/upload_queue.dart';
import 'record_form.dart';
import 'record_sections.dart';
import '../../core/icons.dart';

/// Opens a record (or a blank form when [recordId] is null).
Future<void> showRecordDialog(
  BuildContext context, {
  required String moduleId,
  String? recordId,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => RecordDialog(moduleId: moduleId, recordId: recordId),
  );
}

class RecordDialog extends ConsumerStatefulWidget {
  const RecordDialog({super.key, required this.moduleId, this.recordId});
  final String moduleId;
  final String? recordId;

  @override
  ConsumerState<RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends ConsumerState<RecordDialog> {
  late var _editing = widget.recordId == null;
  var _formEpoch = 0;

  Future<void> _delete(Json record) async {
    final ok = await confirm(
      context,
      title: 'Delete "${record.title()}"?',
      message: 'This cannot be undone.',
    );
    if (!ok) return;
    try {
      await ref
          .read(repositoryProvider)
          .deleteRecord(widget.moduleId, widget.recordId!);
      ref.invalidate(searchResultsProvider(widget.moduleId));
      if (mounted) {
        Navigator.pop(context);
        showMessage(context, 'Deleted');
      }
    } catch (e) {
      if (mounted) showMessage(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final module = ref.watch(moduleByIdProvider(widget.moduleId));
    final fieldsAsync = ref.watch(fieldsProvider(widget.moduleId));
    final recordAsync = widget.recordId == null
        ? const AsyncData<Json>({})
        : ref.watch(
            recordProvider((type: widget.moduleId, id: widget.recordId!)),
          );
    final size = MediaQuery.sizeOf(context);
    final c = context.colors;

    final record = recordAsync.value;
    final title = widget.recordId == null
        ? 'New ${module?.name() ?? ''}'
        : (record?.title() ?? '…');

    final tabsAsync = widget.recordId == null
        ? const AsyncData<List<EntityTab>>([])
        : ref.watch(entityTabsProvider(widget.moduleId));
    final tabs = _dialogTabs(tabsAsync.value ?? const []);

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        // Fills the window up to the inset, so it still reads as a dialog.
        width: size.width,
        height: size.height,
        child: DefaultTabController(
          // A new controller once the configured tabs arrive.
          key: ValueKey(tabs.map((t) => t.id).join(',')),
          length: tabs.length,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: c.shell,
                padding: const EdgeInsets.fromLTRB(4, 12, 12, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Ph.x, size: 15),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          moduleIcon(module, filled: true),
                          size: 16,
                          color: context.scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          module?.name() ?? widget.moduleId,
                          style: TextStyle(color: c.muted, fontSize: 13),
                        ),
                        Icon(Ph.caretRight, size: 11, color: c.muted),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            title,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                    TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [for (final t in tabs) Tab(text: t.name)],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: switch ((fieldsAsync, recordAsync)) {
                  _ when tabsAsync.isLoading && !tabsAsync.hasValue =>
                    const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  (AsyncValue(isLoading: true, hasValue: false), _) ||
                  (
                    _,
                    AsyncValue(isLoading: true, hasValue: false),
                  ) => const Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  (_, AsyncValue(:final error?)) => ErrorState(error: error),
                  _ => TabBarView(
                    children: [
                      for (final t in tabs)
                        _tabBody(
                          t,
                          fieldsAsync.value ?? const [],
                          record ?? {},
                        ),
                    ],
                  ),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The configured tabs, always with somewhere to see the record's fields.
  List<EntityTab> _dialogTabs(List<EntityTab> configured) {
    final details = EntityTab({'id': '_details', 'name': 'Details'});
    if (widget.recordId == null) return [details];
    if (configured.isEmpty) {
      return [
        details,
        EntityTab({
          'id': '_files',
          'name': 'Files',
          'rendertype': 'entitymedia',
        }),
      ];
    }
    return [
      if (!configured.any((t) => t.renderType == 'data')) details,
      ...configured,
    ];
  }

  Widget _tabBody(EntityTab tab, List<FieldDef> defs, Json record) {
    return switch (tab.renderType) {
      'data' =>
        _editing
            ? RecordForm(
                key: ValueKey('form-$_formEpoch'),
                moduleId: widget.moduleId,
                recordId: widget.recordId,
                record: record,
                onSaved: (id) {
                  if (widget.recordId == null) {
                    // Creation: reopen the dialog on the new record.
                    Navigator.pop(context);
                    showRecordDialog(
                      context,
                      moduleId: widget.moduleId,
                      recordId: id,
                    );
                  } else {
                    setState(() {
                      _editing = false;
                      _formEpoch++;
                    });
                  }
                },
                onCancel: () => widget.recordId == null
                    ? Navigator.pop(context)
                    : setState(() {
                        _editing = false;
                        _formEpoch++;
                      }),
              )
            : _viewSections(defs, record),
      'entitymedia' ||
      'entityupload' => _FilesTab(moduleId: widget.moduleId, record: record),
      'entitysubmodules' || 'table' => _RelatedTab(tab: tab, record: record),
      _ => EmptyState(
        icon: Ph.warning,
        title: tab.name,
        message: 'This tab is not available in this app yet.',
      ),
    };
  }

  /// Details grouped by the module's configured views; modules without
  /// views fall back to the flat priority-sorted field list.
  Widget _viewSections(List<FieldDef> defs, Json record) {
    final sections = ref.watch(viewSectionsProvider(widget.moduleId));
    if (sections.isLoading && !sections.hasValue) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final list = sections.value ?? const <ViewSection>[];
    if (list.isEmpty) return _flatDetails(defs, record);
    return ListView(
      children: [
        RecordViewSections(
          moduleId: widget.moduleId,
          record: record,
          onEdit: () => setState(() => _editing = true),
          actions: [_deleteButton(record)],
        ),
      ],
    );
  }

  Widget _deleteButton(Json record) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: context.scheme.error,
        side: BorderSide(color: context.scheme.error.withValues(alpha: 0.5)),
      ),
      onPressed: () => _delete(record),
      icon: const Icon(Ph.trash, size: 14),
      label: const Text('Delete'),
    );
  }

  Widget _flatDetails(List<FieldDef> defs, Json record) {
    final c = context.colors;
    final labels = {for (final f in defs) f.id: f.label()};
    final entries =
        [
          for (final e in record.entries)
            if (!e.key.startsWith('_') &&
                !systemFields.contains(e.key) &&
                displayValue(e.value).isNotEmpty)
              (labels[e.key] ?? e.key, e.value),
        ]..sort((a, b) {
          int rank(String k) => recordFormPriority.indexOf(
            labels.entries.where((l) => l.value == k).firstOrNull?.key ?? k,
          );
          final ra = rank(a.$1), rb = rank(b.$1);
          return (ra < 0 ? 100 : ra).compareTo(rb < 0 ? 100 : rb);
        });
    final thumb = record['_thumbpath'] as String?;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 28,
          runSpacing: 20,
          children: [
            if (thumb != null)
              SizedBox(
                width: 220,
                height: 160,
                child: AssetThumb(
                  sourcepath: thumb,
                  preset: Preset.medium,
                  radius: 10,
                ),
              ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, e) in entries.indexed) ...[
                    if (i > 0) const SizedBox(height: 16),
                    Text(
                      e.$1,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    _valueView(e.$2),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        Row(
          children: [
            FilledButton.icon(
              onPressed: () => setState(() => _editing = true),
              icon: const Icon(Ph.pencilSimple, size: 14),
              label: const Text('Edit'),
            ),
            const Spacer(),
            _deleteButton(record),
          ],
        ),
      ],
    );
  }

  Widget _valueView(Object? v) {
    if (v is List && v.length > 1) {
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [for (final x in v) Pill(displayValue(x))],
      );
    }
    if (isLanguageMap(v)) {
      final m = v as Map;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final e in m.entries)
            Text.rich(
              TextSpan(
                children: [
                  if (m.length > 1)
                    TextSpan(
                      text: '${knownLanguages[e.key] ?? e.key}: ',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12.5,
                      ),
                    ),
                  TextSpan(text: '${e.value}'),
                ],
              ),
            ),
        ],
      );
    }
    return SelectableText(
      displayValue(v),
      style: const TextStyle(fontSize: 14),
    );
  }
}

/// Files stored in the record's folder, with drag-and-drop upload.
class _FilesTab extends ConsumerWidget {
  const _FilesTab({required this.moduleId, required this.record});
  final String moduleId;
  final Json record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folderId = valueIds(record['rootcategory']).firstOrNull;
    final target = RecordTarget(
      moduleId: moduleId,
      recordId: record.id,
      folder: record.sourcepath ?? record.title(),
      label: record.title(),
    );
    final files = folderId == null
        ? null
        : ref.watch(
            adhocSearchProvider((
              module: 'asset',
              query: SearchQuery(hitsPerPage: 200, categoryId: folderId),
            )),
          );
    return UploadDropZone(
      target: target,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Row(
              children: [
                Text(
                  files?.value == null
                      ? 'Files'
                      : '${files!.value!.total} files',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: () async {
                    await pickAndUpload(context, ref, target);
                  },
                  icon: const Icon(Ph.cloudArrowUp, size: 14),
                  label: const Text('Upload files'),
                ),
              ],
            ),
          ),
          Expanded(
            child: files == null
                ? const EmptyState(
                    icon: Ph.cloudArrowUp,
                    title: 'Drop files here',
                    message: 'Files are stored in this record\'s folder.',
                  )
                : files.when(
                    loading: () => const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    error: (e, _) => ErrorState(error: e),
                    data: (r) => r.hits.isEmpty
                        ? const EmptyState(
                            icon: Ph.cloudArrowUp,
                            title: 'No files yet',
                            message: 'Drag files here to add them.',
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 200,
                                  mainAxisSpacing: 14,
                                  crossAxisSpacing: 14,
                                  childAspectRatio: 0.82,
                                ),
                            itemCount: r.hits.length,
                            itemBuilder: (_, i) => GridCard(
                              moduleId: 'asset',
                              record: r.hits[i],
                              selected: false,
                              onSelect: () {},
                              onOpen: () {
                                ref.read(viewerNavigationProvider.notifier).set(
                                  [for (final h in r.hits) h.id],
                                );
                                final router = GoRouter.of(context);
                                Navigator.pop(context);
                                router.push('/asset/${r.hits[i].id}');
                              },
                            ),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Records of another module that point back at this one.
class _RelatedTab extends ConsumerWidget {
  const _RelatedTab({required this.tab, required this.record});
  final EntityTab tab;
  final Json record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final module = tab.renderTable;
    final field = tab.externalId;
    final value = valueIds(record[tab.internalId]).firstOrNull;
    const none = EmptyState(
      icon: Ph.magnifyingGlass,
      title: 'No records found',
    );
    if (module == null || field == null || value == null) return none;
    return ref
        .watch(
          adhocSearchProvider((
            module: module,
            query: SearchQuery(
              hitsPerPage: 200,
              terms: [
                {'field': field, 'operation': 'exact', 'value': value},
              ],
            ),
          )),
        )
        .when(
          loading: () =>
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          error: (e, _) => ErrorState(error: e),
          data: (r) => r.hits.isEmpty
              ? none
              : GridView.builder(
                  padding: const EdgeInsets.all(24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: r.hits.length,
                  itemBuilder: (_, i) => GridCard(
                    moduleId: module,
                    record: r.hits[i],
                    selected: false,
                    onSelect: () {},
                    onOpen: () {
                      if (module != 'asset') {
                        showRecordDialog(
                          context,
                          moduleId: module,
                          recordId: r.hits[i].id,
                        );
                        return;
                      }
                      ref.read(viewerNavigationProvider.notifier).set([
                        for (final h in r.hits) h.id,
                      ]);
                      final router = GoRouter.of(context);
                      Navigator.pop(context);
                      router.push('/asset/${r.hits[i].id}');
                    },
                  ),
                ),
        );
  }
}
