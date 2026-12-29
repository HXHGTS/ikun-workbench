import 'dart:ui';
import 'package:flutter/material.dart';

class GlassPanel extends StatelessWidget {
  final Widget child;
  final double blur;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;
  final double opacity;

  const GlassPanel({
    super.key,
    required this.child,
    this.blur = 0.0,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.opacity = 0.13,
  });

  @override
  Widget build(BuildContext context) {
    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: opacity + 0.05),
            Colors.white.withValues(alpha: (opacity * 0.45).clamp(0.02, 0.2)),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.28),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0A0C28).withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );

    if (blur <= 0.2) {
      return ClipRRect(borderRadius: borderRadius, child: inner);
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: inner,
      ),
    );
  }
}

class GlassButton extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool primary;
  final bool danger;
  final EdgeInsetsGeometry padding;
  final double radius;

  const GlassButton({
    super.key,
    required this.child,
    this.onTap,
    this.primary = false,
    this.danger = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final List<Color> grad = primary
        ? [const Color(0xFF9EA6FF).withValues(alpha: 0.90), const Color(0xFF7B6EF6).withValues(alpha: 0.85)]
        : danger
            ? [const Color(0xFFFF7A96).withValues(alpha: 0.34), const Color(0xFFD94A6C).withValues(alpha: 0.20)]
            : [Colors.white.withValues(alpha: 0.24), const Color(0xFFD7E1FF).withValues(alpha: 0.10)];

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Opacity(
          opacity: disabled ? 0.52 : 1.0,
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: grad,
              ),
              border: Border.all(
                color: danger
                    ? const Color(0xFFFF9DB0).withValues(alpha: 0.55)
                    : Colors.white.withValues(alpha: primary ? 0.65 : 0.40),
              ),
            ),
            child: DefaultTextStyle.merge(
              style: const TextStyle(
                color: Color(0xFFF4F6FF),
                fontSize: 13,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Color(0x660A0C20), blurRadius: 4)],
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class GlassSegment<T> extends StatelessWidget {
  final List<({T value, String label})> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool wrap;

  const GlassSegment({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.wrap = true,
  });

  @override
  Widget build(BuildContext context) {
    final children = items.map((it) {
      final on = it.value == selected;
      return InkWell(
        onTap: () => onChanged(it.value),
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: on
                ? LinearGradient(
                    colors: [
                      const Color(0xFF969EFF).withValues(alpha: 0.60),
                      const Color(0xFFC58CFF).withValues(alpha: 0.42),
                    ],
                  )
                : null,
            color: on ? null : Colors.white.withValues(alpha: 0.08),
            border: Border.all(
              color: on ? Colors.white.withValues(alpha: 0.62) : Colors.white.withValues(alpha: 0.18),
            ),
          ),
          child: Text(
            it.label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              color: Colors.white.withValues(alpha: on ? 1.0 : 0.85),
              shadows: const [Shadow(color: Color(0x660A0C20), blurRadius: 4)],
            ),
          ),
        ),
      );
    }).toList();

    return wrap
        ? Wrap(spacing: 6, runSpacing: 6, children: children)
        : Row(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                Expanded(child: Center(child: children[i])),
                if (i + 1 < children.length) const SizedBox(width: 6),
              ]
            ],
          );
  }
}

class ModelComboField extends StatefulWidget {
  final TextEditingController controller;
  final List<String> models;
  final String hint;
  final bool loading;
  final VoidCallback? onFetch;
  final ValueChanged<String>? onChanged;

  const ModelComboField({
    super.key,
    required this.controller,
    required this.models,
    required this.hint,
    this.loading = false,
    this.onFetch,
    this.onChanged,
  });

  @override
  State<ModelComboField> createState() => _ModelComboFieldState();
}

class _ModelComboFieldState extends State<ModelComboField> {
  Future<void> _openPicker() async {
    // The dialog owns its search controller and disposes it in State.dispose,
    // after the route's exit animation has fully unmounted the dialog.
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _ModelPickerDialog(
        models: widget.models,
        selected: widget.controller.text.trim(),
      ),
    );
    if (!mounted || picked == null) return;
    widget.controller.text = picked;
    widget.onChanged?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: widget.controller,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            onChanged: widget.onChanged,
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 12.5),
              filled: true,
              fillColor: Colors.black.withValues(alpha: 0.22),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF8A93FF)),
              ),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 6),
        GlassButton(
          onTap: _openPicker,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: const Text('▾'),
        ),
        if (widget.onFetch != null) ...[
          const SizedBox(width: 6),
          GlassButton(
            onTap: widget.loading ? null : widget.onFetch,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: widget.loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('↻ 拉取'),
          ),
        ],
      ],
    );
  }
}

class _ModelPickerDialog extends StatefulWidget {
  final List<String> models;
  final String selected;

  const _ModelPickerDialog({required this.models, required this.selected});

  @override
  State<_ModelPickerDialog> createState() => _ModelPickerDialogState();
}

class _ModelPickerDialogState extends State<_ModelPickerDialog> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = widget.models.where((m) => q.isEmpty || m.toLowerCase().contains(q)).toList();
    return Dialog(
      backgroundColor: const Color(0xFF1F2348).withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _searchCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索模型或关闭直接手填…',
                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
                  prefixIcon: const Icon(Icons.search, color: Colors.white70, size: 18),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          '无匹配模型，可直接手填模型 ID',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final m = list[i];
                          final sel = m == widget.selected;
                          return ListTile(
                            dense: true,
                            selected: sel,
                            selectedTileColor: const Color(0xFF8A93FF).withValues(alpha: 0.25),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            title: Text(
                              m,
                              style: TextStyle(
                                color: sel ? const Color(0xFFC9CFFF) : Colors.white,
                                fontSize: 13,
                                fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                            trailing: sel ? const Icon(Icons.check, color: Color(0xFF5DD6A2), size: 17) : null,
                            onTap: () => Navigator.of(context).pop(m),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

InputDecoration glassInputDeco(String hint, {Widget? suffix}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 12.5),
    suffixIcon: suffix,
    filled: true,
    fillColor: Colors.black.withValues(alpha: 0.22),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF8A93FF)),
    ),
    isDense: true,
  );
}
