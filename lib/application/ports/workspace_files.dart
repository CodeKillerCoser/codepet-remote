import 'dart:typed_data';

import '../../core/domain/models.dart';

typedef FileGrant = ({String id, String name, int size});
typedef FileChunk = ({Uint8List bytes, int bytesRead, bool eof});
typedef WorkspaceEntry = ({String name, bool directory});
typedef DirectoryPage = ({List<WorkspaceEntry> entries, bool hasMore});

abstract interface class WorkspaceFilesHost {
  WorkspaceFiles get workspaceFiles;
}

abstract interface class WorkspaceFiles {
  Future<bool> supported();
  Future<DirectoryPage> list(
    RoutedResourceId conversation,
    String path,
    int offset,
  );
  Future<FileGrant> stat(RoutedResourceId conversation, String path);
  Future<FileChunk> read(String id, int offset, int length);
  Future<void> close(String id);
}
