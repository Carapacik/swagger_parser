@TestOn('vm')
@Timeout(Duration(minutes: 12))
library;

import 'dart:io';

import 'package:swagger_parser/swagger_parser.dart';
import 'package:test/test.dart';

import 'support/presence_defaults_driver.dart';
import 'support/test_platforms.dart';

void main() {
  test('builds PATCH presence and defaults with every serializer and HTTP client', () async {
    final Directory dir = await Directory('test')
        .createTemp('generated_presence_defaults_');
    addTearDown(() => dir.delete(recursive: true));
    Future<void> write(String path, String text) async {
      final file = File('${dir.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    Future<void> dart(List<String> args) async {
      final ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        args,
      );
      stdout.writeln(
        '${args.join(' ')}: ${(result.stdout as String).trim().split('\n').last}',
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }

    await write(
      'analysis_options.yaml',
      'analyzer:\n  language:\n    strict-casts: true\n    strict-raw-types: true\n',
    );
    const loader = FileSchemaSourceLoader();
    final folders = <String>[];
    final SchemaSource defaults = await loader.loadPath(
      '../swagger_parser/test/fixtures/defaults/defaults_v3_1.yaml',
    );
    for (final DtoSerializer serializer in DtoSerializer.values) {
      final folder = 'optional_null_${serializer.name}';
      folders.add(folder);
      final GenerationResult result = await const SwaggerParserRunner()
          .generate(
            defaults,
            config: GenerationConfig(
              serializer: serializer,
              usePresenceRecords: true,
              optionalNullHandling: OptionalNullHandling.treatAsMissing,
            ),
          );
      expect(result.diagnostics, isEmpty);
      for (final GeneratedFile file in result.files) {
        await write('$folder/${file.relativePath}', file.content);
      }
      await write('${folder}_checks.dart', optionalNullDriver(folder));
    }
    for (final version in ['2_0', '3_0', '3_1', '3_2']) {
      for (final DtoSerializer serializer in DtoSerializer.values) {
        for (final HttpClientBackend backend in HttpClientBackend.values) {
          for (final records in [false, true]) {
            final folder =
                '${version}_${serializer.name}_${backend.name}_$records';
            folders.add(folder);
            Map<String, String>? expected;
            for (final ext in ['json', 'yaml']) {
              final fixture = 'defaults/defaults_v$version.$ext';
              final GenerationResult result = await const SwaggerParserRunner()
                  .generate(
                    await loader.loadPath(
                      '../swagger_parser/test/fixtures/$fixture',
                    ),
                    loader: loader,
                    config: GenerationConfig(
                      serializer: serializer,
                      httpClient: backend,
                      usePresenceRecords: records,
                    ),
                  );
              expect(result.diagnostics, isEmpty);
              final Map<String, String> files = {
                for (final file in result.files)
                  file.relativePath: file.content,
              };
              expected ??= files;
              expect(files, expected);
            }
            for (final MapEntry<String, String> file in expected!.entries) {
              await write('$folder/${file.key}', file.value);
            }
            await write(
              '${folder}_checks.dart',
              presenceDefaultsDriver(
                folder,
                backend,
                serializer,
                records: records,
              ),
            );
          }
        }
      }
    }
    await write(
      'checks_test.dart',
      [
        "import 'package:test/test.dart';",
        for (final (i, folder) in folders.indexed)
          "import '${folder}_checks.dart' as check$i;",
        'void main() {',
        for (final (i, folder) in folders.indexed)
          "group('$folder', check$i.main);",
        '}',
      ].join('\n'),
    );
    await dart(['run', 'build_runner', 'build']);
    await dart(['analyze', dir.path]);
    await dart(['test', '${dir.path}/checks_test.dart']);
    if (runChromeTests) {
      await dart(['test', '--platform=chrome', '${dir.path}/checks_test.dart']);
    }
  });
}
