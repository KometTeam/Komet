// #***! одна аватарка из истории: ссылка и её photoId
class AvatarPhoto {
  const AvatarPhoto(this.url, this.id, {this.rawUrl});

  final String url;
  final int? id;
  final String? rawUrl;

  String get fullUrl {
    final raw = rawUrl ?? '';
    return raw.isEmpty ? url : raw;
  }

  @override
  bool operator ==(Object other) =>
      other is AvatarPhoto &&
      other.url == url &&
      other.id == id &&
      other.rawUrl == rawUrl;

  @override
  int get hashCode => Object.hash(url, id, rawUrl);

  @override
  String toString() => 'AvatarPhoto($url, $id)';
}

// #***! у истории и профиля ссылки на одно фото разные, сверяем по id;
// самой свежей аватарки в истории может ещё не быть, добавляем её сами
List<AvatarPhoto> buildAvatarPhotos({
  required List<String> urls,
  required List<int?> ids,
  String? baseUrl,
  String? baseRawUrl,
  int? mainPhotoId,
}) {
  final base = baseUrl ?? '';
  AvatarPhoto photoAt(int i) {
    final url = urls[i];
    final id = i < ids.length ? ids[i] : null;
    final isMain = url == base || (id != null && id == mainPhotoId);
    return AvatarPhoto(url, id, rawUrl: isMain ? baseRawUrl : null);
  }

  final photos = [for (var i = 0; i < urls.length; i++) photoAt(i)];
  if (base.isEmpty) return photos;
  final known =
      (mainPhotoId != null && ids.contains(mainPhotoId)) || urls.contains(base);
  if (!known) {
    photos.insert(0, AvatarPhoto(base, mainPhotoId, rawUrl: baseRawUrl));
  }
  return photos;
}

int indexOfMainAvatar(List<AvatarPhoto> photos, int? mainPhotoId) {
  if (mainPhotoId == null) return 0;
  final at = photos.indexWhere((p) => p.id == mainPhotoId);
  return at < 0 ? 0 : at;
}
