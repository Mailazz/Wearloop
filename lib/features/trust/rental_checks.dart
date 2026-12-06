import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/media.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/v4.dart';

/// Rent request card ke neeche: before/after photos + "Report a problem".
class RentalChecksSection extends StatefulWidget {
  final String requestId;
  final String status; // accepted | on_rent | returned
  const RentalChecksSection({super.key, required this.requestId, required this.status});
  @override
  State<RentalChecksSection> createState() => _RentalChecksSectionState();
}

class _RentalChecksSectionState extends State<RentalChecksSection> {
  List<Map<String, dynamic>> _checks = [];
  final Map<String, String> _urls = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant RentalChecksSection old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) _load();
  }

  Future<void> _load() async {
    try {
      final c = await MoneyRepo().rentalChecks(widget.requestId);
      for (final ch in c) {
        for (final p in (ch['photos'] as List)) {
          final k = p.toString();
          if (!_urls.containsKey(k)) {
            try {
              _urls[k] = await MoneyRepo().signed('rental-checks', k);
            } catch (_) {}
          }
        }
      }
      if (mounted) setState(() => _checks = c);
    } catch (_) {}
  }

  Future<void> _add(String type) async {
    setState(() => _busy = true);
    try {
      final l = await pickImages(limit: 8);
      if (l.isEmpty) return;
      await MoneyRepo().addRentalCheck(widget.requestId, type, [for (final p in l.take(8)) (p.bytes, p.ext)]);
      if (mounted) toast(context, 'Photos added.');
      await _load();
    } catch (e) {
      if (mounted) toast(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _group(String type, String title) {
    final items = _checks.where((c) => c['type'] == type).toList();
    final canAdd = type == 'before' ? widget.status != 'returned' : widget.status != 'accepted';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title.toUpperCase(), style: ts(10, w: FontWeight.w600, ls: 1.5, color: V.maroon)),
      const SizedBox(height: 6),
      if (items.isEmpty)
        Text('No photos yet', style: ts(11, w: FontWeight.w300, color: V.muted))
      else
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in items)
            for (final p in (c['photos'] as List))
              if (_urls[p.toString()] != null)
                ClipRRect(borderRadius: BorderRadius.circular(10), child: NetImage(_urls[p.toString()]!, width: 56, height: 56)),
        ]),
      if (canAdd)
        TextButton(
          onPressed: _busy ? null : () => _add(type),
          style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 30)),
          child: Text('+ ADD ${type.toUpperCase()} PHOTOS', style: ts(10.5, w: FontWeight.w600, ls: 1.2, color: V.maroon)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: V.divider)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(VI.camera, size: 16, color: V.maroon),
          const SizedBox(width: 8),
          Expanded(child: Text('Condition photos', style: ts(12, w: FontWeight.w500))),
        ]),
        const SizedBox(height: 4),
        Text('Take photos before handover and after return. They protect both of you.', style: ts(10.5, w: FontWeight.w300, color: V.muted, h: 1.5)),
        const SizedBox(height: 12),
        _group('before', 'Before'),
        const SizedBox(height: 10),
        _group('after', 'After'),
        const Divider(height: 22, color: V.divider),
        GestureDetector(
          onTap: () => context.push('/problem/${widget.requestId}'),
          child: Row(children: [
            const Icon(VI.flag, size: 15, color: V.muted),
            const SizedBox(width: 8),
            Text('Report a problem', style: ts(11.5, w: FontWeight.w400, color: V.muted)),
          ]),
        ),
      ]),
    );
  }
}
