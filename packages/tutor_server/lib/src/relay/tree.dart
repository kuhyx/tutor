/// The tutor's part of the database: every path here is below `tutor/v1-e2e`.
library;

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';

/// Which nodes are sealed. A write to any other path is refused, so a new node
/// cannot leave in plain text by accident.
final RelayLayout tutorLayout = RelayLayout(
  treeBase,
  clear: treeClear,
  units: treeUnits,
);

/// The sealed tree of the tutor.
class Tree {
  /// Over [client], whose layout is [tutorLayout]. [sleep] is the wait between
  /// two connections of a stream.
  new(this.client, {Sleep? sleep}) : _stream = RtdbStream(client, sleep: sleep);

  /// The database.
  final RtdbClient client;
  final RtdbStream _stream;

  String _at(String path) => '${client.layout.root}/$path';

  /// The value at [path]; null when there is none.
  Future<Object?> get(String path, {Map<String, String> query = const {}}) =>
      client.get(_at(path), query: query);

  /// As [get], with the tag for a conditional write.
  Future<Tagged> tagged(String path) => client.getTagged(_at(path));

  /// Writes [value] at [path] and returns it as stored: the database fills in
  /// its own time.
  Future<Object?> put(String path, Object? value) =>
      client.put(_at(path), value);

  /// Writes [value] at [path] only if the node still has the tag [etag].
  Future<ConditionalResult> putIfMatch(
    String path,
    Object? value,
    String etag,
  ) => client.putIfMatch(_at(path), value, etag);

  /// Merges [values] into the map at [path]; a null removes its key.
  Future<void> patch(String path, Json values) =>
      client.patch(_at(path), values);

  /// Removes [path].
  Future<void> delete(String path) => client.delete(_at(path));

  /// Removes [path] only if the node still has the tag [etag].
  Future<ConditionalResult> deleteIfMatch(String path, String etag) =>
      client.deleteIfMatch(_at(path), etag);

  /// What happens at [path], opened; it connects again until it is cancelled.
  Stream<RtdbEvent> listen(
    String path, {
    Map<String, String> query = const {},
  }) => _stream.listen(_at(path), query: query);

  /// Notes that [value] was written at [path] past this tree: a [Lease] has the
  /// [client] itself.
  void saw(String path, Object? value) {}

  /// Ends the connection.
  Future<void> close() async => client.close();
}
