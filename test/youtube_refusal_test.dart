import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:monolith/src/core/services/media_downloader.dart';

void main() {
  test('a refused video probe does not discard the audio streams', () async {
    final client = AudioFirstYoutubeClient(
      MockClient((request) async => http.Response('', 403, request: request)),
    );
    addTearDown(client.close);

    final url = Uri.parse('https://example.test/videoplayback');
    expect((await client.head(url)).statusCode, 200);
    // Only the probe is relaxed: a real refusal still surfaces.
    expect((await client.get(url)).statusCode, 403);
  });

  test('other probe failures pass through', () async {
    final client = AudioFirstYoutubeClient(
      MockClient((request) async => http.Response('', 404, request: request)),
    );
    addTearDown(client.close);

    final url = Uri.parse('https://example.test/videoplayback');
    expect((await client.head(url)).statusCode, 404);
  });

  test('refusals explain the cause and survive being mapped twice', () {
    final blocked = youtubeRefusalMessage(
      'HttpException: Audio source returned HTTP 403',
    )!;
    final signIn = youtubeRefusalMessage(
      "Sign in to confirm you're not a bot",
    )!;

    expect(blocked, contains('outside its own app'));
    expect(signIn, contains('Try again later'));
    expect(youtubeRefusalMessage(blocked), blocked);
    expect(youtubeRefusalMessage(signIn), signIn);
    expect(youtubeRefusalMessage('SocketException: offline'), isNull);
  });
}
