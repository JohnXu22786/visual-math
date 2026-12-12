class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    required this.sha256,
  });
  final String name;
  final Uri url;
  final int size;
  final String sha256;

  factory ReleaseAsset.parse(Map<String, dynamic> json) {
    final name = json['name'];
    final rawUrl = json['browser_download_url'];
    final size = json['size'];
    final digest = json['digest'];
    final uri = rawUrl is String ? Uri.tryParse(rawUrl) : null;
    final hash = digest is String && digest.startsWith('sha256:')
        ? digest.substring(7)
        : '';
    if (name is! String ||
        name.isEmpty ||
        !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name) ||
        name == '.' ||
        name == '..' ||
        size is! int ||
        size <= 0 ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        !uri.path.startsWith('/JohnXu22786/visual-math/releases/download/') ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const FormatException(
        'Release asset is missing trusted download metadata.',
      );
    }
    return ReleaseAsset(
      name: name,
      url: uri,
      size: size,
      sha256: hash.toLowerCase(),
    );
  }
}
