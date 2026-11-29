import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';

ImageProvider thumbnailProvider(ImageProvider source, int width) =>
    ResizeImage(source, width: width);

ImageProvider networkThumbnailProvider(String url, int width) =>
    thumbnailProvider(CachedNetworkImageProvider(url), width);
