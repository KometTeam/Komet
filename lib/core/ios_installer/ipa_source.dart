import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../config/build_profile.dart';
import '../config/launch_flags.dart';
import '../utils/update_checker.dart';
import 'ipa_cache.dart';
import 'models.dart';

class IosIpaBuild {
  const IosIpaBuild({
    required this.version,
    required this.asset,
    this.notes = '',
  });

  final String version;
  final UpdateAsset asset;
  final String notes;
}

class IosIpaSource {
  IosIpaSource({required IosIpaCache cache}) : _cache = cache;

  final IosIpaCache _cache;

  static const _owner = 'KometTeam';
  static const _repo = 'Komet';
  static const _preferredAsset = 'Komet-ios-unsigned.ipa';
  static const _fallbackAsset = 'Komet-ios-pseudosigned.ipa';
  static const _maxAge = Duration(minutes: 10);

  IosIpaBuild? _cachedBuild;
  DateTime? _cachedAt;

  static bool get isConfigured => !BuildProfile.isAppStoreBuild;

  static Uri? get sourceUri {
    final raw = LaunchFlags.iosReleaseUrl.trim();
    if (raw.isEmpty) return null;
    return Uri.tryParse(raw);
  }

  Future<IosIpaBuild?> latest() async {
    final cached = _cachedBuild;
    final cachedAt = _cachedAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _maxAge) {
      return cached;
    }
    final build = await _loadLatest();
    if (build != null) {
      _cachedBuild = build;
      _cachedAt = DateTime.now();
    }
    return build;
  }

  Future<IosIpaBuild?> _loadLatest() async {
    final uri = sourceUri;
    if (uri == null) return _latestFromGitHub();
    if (uri.path.toLowerCase().endsWith('.ipa')) {
      final segments = uri.pathSegments;
      final tag =
          segments.length >= 2 && segments[segments.length - 2] == 'download'
          ? segments[segments.length - 3]
          : '';
      return IosIpaBuild(
        version: uri.queryParameters['version'] ?? tag,
        asset: UpdateAsset(
          name: segments.isEmpty ? 'Komet.ipa' : segments.last,
          url: uri.toString(),
          size: 0,
          sha256: uri.queryParameters['sha256'] ?? '',
        ),
      );
    }
    final manifest = await _fetchManifest(uri);
    if (manifest == null) return null;
    final ipa = manifest.assets.where(_isIpa).firstOrNull;
    if (ipa == null) return null;
    return IosIpaBuild(
      version: manifest.version,
      asset: ipa,
      notes: manifest.notes,
    );
  }

  Future<IosIpaBuild?> _latestFromGitHub() async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$_owner/$_repo/releases?per_page=10',
    );
    final releases = await _getJson(uri);
    if (releases is! List) return null;
    for (final entry in releases) {
      if (entry is! Map) continue;
      if (entry['draft'] == true) continue;
      final assets = entry['assets'];
      if (assets is! List) continue;
      Map? chosen;
      for (final asset in assets) {
        if (asset is! Map) continue;
        if (asset['name'] == _preferredAsset) {
          chosen = asset;
          break;
        }
        if (asset['name'] == _fallbackAsset) chosen ??= asset;
      }
      if (chosen == null) continue;
      final url = chosen['browser_download_url'];
      final version = entry['tag_name'];
      if (url is! String || url.isEmpty) continue;
      final size = chosen['size'];
      final digest = chosen['digest'];
      return IosIpaBuild(
        version: version is String ? version : '',
        asset: UpdateAsset(
          name: '${chosen['name'] ?? _preferredAsset}',
          url: url,
          size: size is int ? size : 0,
          sha256: digest is String && digest.startsWith('sha256:')
              ? digest.substring('sha256:'.length)
              : '',
        ),
        notes: entry['body'] is String ? entry['body'] as String : '',
      );
    }
    return null;
  }

  bool isNewer(String candidate, String installed) {
    final next = _versionParts(candidate);
    final current = _versionParts(installed);
    final length = next.length > current.length ? next.length : current.length;
    for (var i = 0; i < length; i++) {
      final a = i < next.length ? next[i] : 0;
      final b = i < current.length ? current[i] : 0;
      if (a != b) return a > b;
    }
    return false;
  }

  Future<File> download(
    IosIpaBuild release, {
    void Function(double progress)? onProgress,
  }) async {
    final cached = await _cache.lookup(release.version);
    if (cached != null) {
      if (release.asset.sha256.isEmpty ||
          await IosIpaCache.digestOf(cached) ==
              release.asset.sha256.toLowerCase()) {
        return cached;
      }
      await cached.delete();
    }
    final target = await _cache.reservationPath(release.version);
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(release.asset.url));
      request.headers.set(HttpHeaders.userAgentHeader, 'KometIosInstaller');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw IosInstallerException(
          'NETWORK',
          'The release server answered ${response.statusCode}',
        );
      }
      final total = release.asset.size > 0
          ? release.asset.size
          : response.contentLength;
      final sink = target.openWrite();
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      var received = 0;
      try {
        await for (final chunk in response) {
          received += chunk.length;
          hasher.add(chunk);
          sink.add(chunk);
          if (total > 0) {
            onProgress?.call(received / total);
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
        hasher.close();
      }
      final digest = digestSink.value;
      return await _cache.commit(
        version: release.version,
        sha256: release.asset.sha256.isNotEmpty
            ? release.asset.sha256
            : '${digest ?? ''}',
        expectedSize: release.asset.size,
      );
    } on IosInstallerException {
      rethrow;
    } on SocketException catch (error) {
      throw IosInstallerException('NETWORK', error.message);
    } catch (error) {
      throw IosInstallerException(
        'NETWORK',
        'The IPA could not be downloaded: $error',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<AppUpdateInfo?> _fetchManifest(Uri uri) async {
    final decoded = await _getJson(uri);
    if (decoded is! Map) return null;
    return AppUpdateInfo.tryParse(
      decoded.map((key, value) => MapEntry('$key', value)),
    );
  }

  Future<Object?> _getJson(Uri uri) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers
        ..set(HttpHeaders.userAgentHeader, 'KometIosInstaller')
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final body = await utf8.decodeStream(response);
      return jsonDecode(body);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  bool _isIpa(UpdateAsset asset) => asset.name.toLowerCase().endsWith('.ipa');

  List<int> _versionParts(String version) {
    final cleaned = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    return cleaned
        .split(RegExp(r'[._+-]'))
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
