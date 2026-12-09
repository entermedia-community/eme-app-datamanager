import 'package:eme_data_app/core/ph.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/values.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Record details grouped into sections by the module's configured views
/// (`module/<id>/views?systemdefined=false` + `module/<id>/viewfields`),
/// the same mechanism the asset viewer's details panel uses.
class RecordViewSections extends ConsumerWidget {
  const RecordViewSections({
    super.key,
    required this.moduleId,
    required this.record,
    this.onEdit,
    this.actions = const [],
  });
  final String moduleId;
  final Json record;

  /// Shown on the first section's header.
  final VoidCallback? onEdit;

  /// Extra buttons rendered after the sections (e.g. Delete).
  final List<Widget> actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    Widget section(
      String title,
      List<(String, Object?)> rows, {
      VoidCallback? onEdit,
    }) {
      final seen = <String>{};
      final visible = rows
          .where(
            (r) =>
                seen.add(r.$1) && r.$2 != null && displayValue(r.$2).isNotEmpty,
          )
          .toList();
      if (visible.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  title,
                  style: context.text.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (onEdit != null)
                  TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Ph.pencilSimple, size: 13),
                    label: const Text('Edit'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final r in visible)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(
                        r.$1,
                        style: TextStyle(
                          color: c.muted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(child: _value(context, r.$2)),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    Object? fieldValue(FieldDef f) {
      final v = record[f.id];
      if (v == null) return null;
      if (f.id == 'filesize') return formatBytes(v);
      if (f.id == 'width' && record['height'] != null) {
        return '$v × ${record['height']} px';
      }
      if (f.id == 'height' && record['width'] != null) return null;
      return v;
    }

    final sections = ref.watch(viewSectionsProvider(moduleId));
    final thumb = record['_thumbpath'] as String?;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (thumb != null) ...[
            SizedBox(
              width: 220,
              height: 160,
              child: AssetThumb(
                sourcepath: thumb,
                preset: Preset.medium,
                radius: 10,
              ),
            ),
            const SizedBox(height: 22),
          ],
          sections.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (e, _) => ErrorState(
              error: e,
              onRetry: () => ref.invalidate(viewSectionsProvider(moduleId)),
            ),
            data: (list) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, s) in list.indexed)
                  section(s.view.name, [
                    for (final f in s.fields) (f.label(), fieldValue(f)),
                  ], onEdit: i == 0 ? onEdit : null),
              ],
            ),
          ),
          if (actions.isNotEmpty) Row(spacing: 12, children: actions),
        ],
      ),
    );
  }

  Widget _value(BuildContext context, Object? v) {
    if (v is List) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final x in v)
            if (displayValue(x).isNotEmpty && displayValue(x) != 'All')
              Pill(displayValue(x)),
        ],
      );
    }
    if (isLanguageMap(v)) {
      final m = v as Map;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final e in m.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (m.length > 1)
                      TextSpan(
                        text: '${knownLanguages[e.key] ?? e.key}: ',
                        style: TextStyle(color: context.colors.muted),
                      ),
                    TextSpan(text: '${e.value}'),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return SelectableText(
      displayValue(v),
      style: const TextStyle(fontSize: 14, height: 1.4),
    );
  }
}
