// Adapted from Orca markdown-file-path-detection.ts (third_party/orca/LICENSE).
// Detection only produces a candidate. Never fetch content during rendering.
const textExtensions = {
  'ts',
  'tsx',
  'js',
  'jsx',
  'mjs',
  'cjs',
  'json',
  'jsonc',
  'css',
  'scss',
  'sass',
  'less',
  'html',
  'htm',
  'md',
  'mdx',
  'markdown',
  'txt',
  'py',
  'rb',
  'go',
  'rs',
  'java',
  'kt',
  'kts',
  'swift',
  'c',
  'h',
  'cc',
  'cpp',
  'hpp',
  'cs',
  'php',
  'sh',
  'bash',
  'zsh',
  'fish',
  'yml',
  'yaml',
  'toml',
  'ini',
  'cfg',
  'conf',
  'lock',
  'sql',
  'graphql',
  'gql',
  'proto',
  'xml',
  'svg',
  'vue',
  'svelte',
  'astro',
  'dart',
  'log',
  'csv',
  'tsv',
  'diff',
  'patch',
  'gradle',
};
const imageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};
const documentExtensions = {
  'pdf',
  'docx',
  'doc',
  'ppt',
  'pptx',
  'xls',
  'xlsx',
  'odt',
  'rtf',
};
const _extensions = {
  ...textExtensions,
  ...imageExtensions,
  ...documentExtensions,
  'zip',
  'gz',
  'tgz',
  'apk',
  'tar',
  'rar',
  '7z',
  'dmg',
  'mp4',
  'mov',
  'mp3',
  'wav',
  'm4a',
  'webm',
};
final _windows = RegExp(r'^[a-zA-Z]:[/\\]');
final _location = RegExp(r'(?::\d+(?::\d+)?|#L\d+(?:C\d+)?(?:-L?\d+)?)$');

String? workspaceLink(String? href) {
  if (href == null || href.isEmpty || href.length > 4096) return null;
  var path = href.trim();
  if (!_windows.hasMatch(path)) {
    final uri = Uri.tryParse(path);
    if (uri == null ||
        uri.hasAuthority && uri.host.isNotEmpty ||
        uri.hasScheme && uri.scheme != 'file' ||
        uri.hasQuery ||
        path.startsWith('//')) {
      return null;
    }
    try {
      path = Uri.decodeComponent(path.split('#').first);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
    if (uri.scheme == 'file') {
      path = path.replaceFirst(
        RegExp(r'^file:(?://)?', caseSensitive: false),
        '',
      );
      if (path.startsWith('/') && _windows.hasMatch(path.substring(1))) {
        path = path.substring(1);
      }
    }
  }
  path = path.replaceFirst(_location, '').replaceAll('\\', '/');
  if (path.isEmpty ||
      path.startsWith('//') ||
      path.endsWith('/') ||
      path.contains(RegExp(r'[\x00-\x1f]')) ||
      path.split('/').contains('..')) {
    return null;
  }
  if (path.replaceFirst(_windows, '').contains(':')) return null;
  return path;
}

// Keep literal text intact, including inline code and the original copy action.
final _pathToken = RegExp(r'`([^`\n]+)`|[^\s`<>"\[\]()，。；：、！？]+');
Iterable<String> messageFilePaths(String text) sync* {
  final seen = <String>{};
  for (final m in _pathToken.allMatches(text)) {
    if (m.start > 0 &&
        text[m.start - 1] == '(' &&
        m.start > 1 &&
        text[m.start - 2] == ']') {
      continue;
    }
    if (m.end < text.length && text.startsWith('](', m.end)) continue;
    final value = (m[1] ?? m[0]!).replaceFirst(RegExp(r'[,;.!?]+$'), '');
    if (!value.contains('.') || value.contains('@')) continue;
    final path = workspaceLink(value);
    if (path == null ||
        !_extensions.contains(path.split('.').last.toLowerCase())) {
      continue;
    }
    if (seen.add(path)) yield path;
    if (seen.length >= 8) return;
  }
}
