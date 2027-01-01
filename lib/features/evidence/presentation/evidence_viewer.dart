import 'dart:async';

import 'package:flutter/material.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Clickable evidence thumbnail backed by a short-lived signed URL.
///
/// The private bucket is never made public and no permanent URL is stored. The
/// URL is resolved on demand through the existing authenticated Supabase
/// client (`TaskProvider.evidenceUrl`), so Storage RLS still applies.
class EvidenceThumbnail extends StatefulWidget {
  final String label;
  final String taskId;
  final String evidenceType;
  final String storagePath;
  final Future<String?> Function() resolveUrl;

  const EvidenceThumbnail({
    super.key,
    required this.label,
    required this.taskId,
    required this.evidenceType,
    required this.storagePath,
    required this.resolveUrl,
  });

  @override
  State<EvidenceThumbnail> createState() => _EvidenceThumbnailState();
}

class _EvidenceThumbnailState extends State<EvidenceThumbnail> {
  late Future<String?> _urlFuture;

  @override
  void initState() {
    super.initState();
    _urlFuture = widget.resolveUrl();
  }

  @override
  void didUpdateWidget(EvidenceThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storagePath != widget.storagePath) {
      _urlFuture = widget.resolveUrl();
    }
  }

  void _retry() {
    setState(() {
      _urlFuture = widget.resolveUrl();
    });
  }

  void _open(String url) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => EvidenceViewerPage(
          imageUrl: url,
          title: widget.label,
          taskId: widget.taskId,
          evidenceType: widget.evidenceType,
          storagePath: widget.storagePath,
          resolveUrl: widget.resolveUrl,
          heroTag: _heroTag,
        ),
      ),
    );
  }

  String get _heroTag => 'evidence-${widget.storagePath}';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: TextStyle(color: Colors.grey[600], fontSize: AppTheme.typeMeta),
          ),
          const SizedBox(height: 8),
          FutureBuilder<String?>(
            future: _urlFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return _box(const Center(child: CircularProgressIndicator()));
              }

              final url = snapshot.data;
              if (url == null || url.isEmpty) {
                return _box(_errorState());
              }

              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _open(url),
                child: Hero(
                  tag: _heroTag,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      url,
                      height: 150,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return _box(
                          const Center(child: CircularProgressIndicator()),
                        );
                      },
                      errorBuilder: (context, error, stackTrace) =>
                          _box(_errorState()),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Text(
            'Ketuk untuk memperbesar',
            style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _box(Widget child) {
    return Container(
      height: 150,
      width: double.infinity,
      color: Colors.grey[200],
      child: child,
    );
  }

  Widget _errorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image, color: Colors.grey),
            const SizedBox(height: 4),
            const Text(
              'Bukti tidak dapat dimuat.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppTheme.typeMeta, color: Colors.grey),
            ),
            TextButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Coba Lagi'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen, zoomable/panable evidence viewer.
class EvidenceViewerPage extends StatefulWidget {
  final String imageUrl;
  final String title;
  final String taskId;
  final String evidenceType;
  final String storagePath;
  final Future<String?> Function() resolveUrl;
  final String heroTag;

  const EvidenceViewerPage({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.taskId,
    required this.evidenceType,
    required this.storagePath,
    required this.resolveUrl,
    required this.heroTag,
  });

  @override
  State<EvidenceViewerPage> createState() => _EvidenceViewerPageState();
}

class _EvidenceViewerPageState extends State<EvidenceViewerPage> {
  late String _url;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _url = widget.imageUrl;
  }

  Future<void> _refreshUrl() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final url = await widget.resolveUrl();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (url == null || url.isEmpty) {
        _error = 'Bukti tidak dapat diakses.';
      } else {
        _url = url;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Tutup',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Task: ${widget.taskId}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Text(
                  'Tipe: ${widget.evidenceType}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Text(
                  'Path: ${widget.storagePath}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          Expanded(
            child: _error != null
                ? _buildError()
                : Hero(
                    tag: widget.heroTag,
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 5,
                      panEnabled: true,
                      scaleEnabled: true,
                      child: Center(
                        child: Image.network(
                          _url,
                          fit: BoxFit.contain,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            );
                          },
                          errorBuilder: (context, error, stackTrace) =>
                              _buildError(),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 56,
            ),
            const SizedBox(height: 8),
            const Text(
              'Bukti tidak dapat dimuat.',
              style: TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 4),
            Text(
              _error ?? 'Periksa koneksi atau sesi Anda.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: AppTheme.typeMeta),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _loading ? null : _refreshUrl,
              icon: const Icon(Icons.refresh),
              label: Text(_loading ? 'Memuat...' : 'Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}
