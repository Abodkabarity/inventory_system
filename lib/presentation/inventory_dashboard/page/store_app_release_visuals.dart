part of 'store_app_release_page.dart';

class _ReleaseHeading extends StatelessWidget {
  const _ReleaseHeading(this.label, this.icon);
  final String label;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: const Color(0xffe7f7ff),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: _accent, size: 21),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
      ),
    ],
  );
}

class _ReleasePanel extends StatelessWidget {
  const _ReleasePanel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffe0edf5)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x08085a80),
          offset: Offset(0, 5),
          blurRadius: 18,
        ),
      ],
    ),
    child: child,
  );
}

class _ApplicationBanner extends StatelessWidget {
  const _ApplicationBanner({
    super.key,
    required this.name,
    required this.version,
    required this.compact,
  });
  final String name;
  final String? version;
  final bool compact;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xffe0f5ff), Color(0xffc9effd)],
      ),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Stack(
      children: [
        if (!compact)
          const Positioned(
            right: -30,
            bottom: -100,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0x33ffffff),
                shape: BoxShape.circle,
              ),
              child: SizedBox(width: 500, height: 300),
            ),
          ),
        Padding(
          padding: EdgeInsets.all(compact ? 22 : 30),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 5,
                          height: 32,
                          decoration: BoxDecoration(
                            color: _accent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            name,
                            style: TextStyle(
                              color: _ink,
                              fontSize: compact ? 26 : 36,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Manage Android application releases',
                      style: TextStyle(color: _muted, fontSize: 17),
                    ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xbbffffff),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (version != null)
                            const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.circle,
                                  size: 9,
                                  color: Color(0xff07863d),
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Live',
                                  style: TextStyle(
                                    color: Color(0xff07863d),
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          Text(
                            version == null
                                ? 'No release published'
                                : 'Current version  $version',
                            style: const TextStyle(
                              color: _ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 24),
                const _AndroidUploadArt(),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _AndroidUploadArt extends StatelessWidget {
  const _AndroidUploadArt();
  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/images/app_updates_android.png',
    width: 340,
    height: 190,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
  );
}

class _UpdatePolicyOptions extends StatelessWidget {
  const _UpdatePolicyOptions({
    required this.requiredUpdate,
    required this.onChanged,
  });
  final bool requiredUpdate;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      Widget choice(bool value, String title, String detail, IconData icon) {
        final selected = requiredUpdate == value;
        return Semantics(
          selected: selected,
          button: true,
          child: Material(
            color: selected ? const Color(0xffeaf8ff) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onChanged == null ? null : () => onChanged!(value),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: selected ? _accent : const Color(0xffd5e1ee),
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 22, color: selected ? _accent : _muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: _ink,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            detail,
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 20,
                      color: selected ? _accent : const Color(0xffbac8d5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      final optional = choice(
        false,
        'Optional',
        'Staff can choose Later',
        Icons.schedule_outlined,
      );
      final requiredOption = choice(
        true,
        'Required',
        'Staff must update',
        Icons.lock_outline_rounded,
      );
      return constraints.maxWidth < 410
          ? Column(
              children: [optional, const SizedBox(height: 10), requiredOption],
            )
          : Row(
              children: [
                Expanded(child: optional),
                const SizedBox(width: 12),
                Expanded(child: requiredOption),
              ],
            );
    },
  );
}
