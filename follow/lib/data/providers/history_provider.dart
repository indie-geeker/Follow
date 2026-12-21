import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/data/providers/api_provider.dart';

part 'history_provider.g.dart';

@Riverpod(keepAlive: true)
Future<List<Track>> history(Ref ref) async {
  return ref.read(apiServiceProvider).getHistory();
}
