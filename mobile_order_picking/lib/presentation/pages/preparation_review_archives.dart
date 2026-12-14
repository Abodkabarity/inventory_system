import 'package:flutter/material.dart';
import '../../domain/preparation_recovery.dart';
import '../../core/store_branch_identity_registry.dart';

class PreparationReviewButton extends StatelessWidget {
  final Object repository;
  const PreparationReviewButton({super.key, required this.repository});
  @override
  Widget build(BuildContext context) => repository is! PreparationRecovery
      ? const SizedBox.shrink()
      : IconButton(
          tooltip: 'Saved work for review',
          icon: const Icon(Icons.inventory_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PreparationReviewArchives(
                repository: repository as PreparationRecovery,
              ),
            ),
          ),
        );
}

class PreparationReviewArchives extends StatefulWidget {
  final PreparationRecovery repository;
  const PreparationReviewArchives({super.key, required this.repository});
  @override
  State<PreparationReviewArchives> createState() =>
      _PreparationReviewArchivesState();
}

class _PreparationReviewArchivesState extends State<PreparationReviewArchives> {
  late Future<List<Map<String, dynamic>>> entries = widget.repository
      .reviewArchives();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Saved work for review')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: entries,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () =>
                  setState(() => entries = widget.repository.reviewArchives()),
              child: const Text('Could not read saved work. Retry'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snapshot.data!;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Saved on this device for Store review. These previous sessions cannot be edited or uploaded into a new session.',
              style: TextStyle(fontSize: 16, height: 1.5),
            ),
            const SizedBox(height: 18),
            if (rows.isEmpty)
              const Text('No previous sessions saved for review.'),
            for (final entry in rows) _archive(entry),
          ],
        );
      },
    ),
  );

  Widget _archive(Map<String, dynamic> entry) {
    final workspace = entry['workspace'] as Map;
    final lease = workspace['lease'] as Map;
    final products = {
      for (final item in workspace['items'] as List) item['item_code']: item,
    };
    final dirty = workspace['dirty'] as Map? ?? {};
    final pending = workspace['pending'] as Map?;
    return Card(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.only(bottom: 16),
      child: ExpansionTile(
        title: Text(
          '${StoreBranchIdentityRegistry.displayName(lease['branch'] as String)} / ${lease['category']}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '${lease['picker_name']} · ${lease['date'].toString().split('T').first}\n${dirty.length} local changes${pending == null ? '' : ' · Upload response unconfirmed'}',
        ),
        children: [
          for (final line in workspace['lines'] as List)
            ListTile(
              title: Text(
                '${products[line['item_code']]?['item_name'] ?? line['item_code']}',
              ),
              subtitle: Text(
                '${line['item_code']} · ${dirty.containsKey(line['item_code']) ? 'Local change' : 'Downloaded result'}',
              ),
              trailing: Text(
                '${line['qty']}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          if (pending != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText('Saved upload reference: ${pending['id']}'),
            ),
        ],
      ),
    );
  }
}
