bool isMaxExternalCallback(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http' && scheme != 'max') return false;
  final host = uri.host.toLowerCase();
  if (host != 'max.ru' && host != 'www.max.ru') return false;
  return uri.queryParameters['externalCallback'] == '1';
}
