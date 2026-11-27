import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:smart_logs/smart_logs.dart';

/// Points path_provider at a temp folder of the test.
class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getExternalStoragePath() async => root;
}

const MethodChannel _diskSpaceChannel = MethodChannel('disk_space_upgrade');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory logs;
  late DateTime now;

  File logFile(String day) => File('${logs.path}/$day.log');

  void mockDiskSpace(Future<Object?> Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_diskSpaceChannel, handler);
  }

  /// The lines of a log file that follow its head text.
  List<String> entriesOf(File file) {
    final lines = file.readAsStringSync().split('\n');
    final lastHeadLine =
        lines.lastIndexWhere((l) => RegExp(r'^\*+$').hasMatch(l));
    return lines.sublist(lastHeadLine + 1).where((l) => l.isNotEmpty).toList();
  }

  int headTextCount(File file) =>
      'appVersion: '.allMatches(file.readAsStringSync()).length;

  setUp(() {
    root = Directory.systemTemp.createTempSync('smart_logs_test');
    logs = Directory('${root.path}/Logs');
    PathProviderPlatform.instance = _FakePathProvider(root.path);
    PackageInfo.setMockInitialValues(
      appName: 'Test App',
      packageName: 'com.example.test',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
    mockDiskSpace((call) async => 2000.0);

    Slog.resetForTesting();
    now = DateTime(2026, 11, 25, 15, 12, 10);
    Slog.clock = () => now;
  });

  tearDown(() {
    Slog.resetForTesting();
    mockDiskSpace(null);
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('entry format', () {
    test('a plain entry keeps its format and ends its line', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'hello');

      expect(
        logFile('25-11-2026').readAsStringSync(),
        endsWith('25-11-2026 03:12:10 PM: Message : hello\n'),
      );
    });

    test('the entry after an exception starts on its own line', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(
          text: 'api failed', exception: const FormatException('bad'));
      await Slog.instance.summaryLog(text: 'next');

      expect(entriesOf(logFile('25-11-2026')), [
        '25-11-2026 03:12:10 PM: Message : api failed',
        '\t\tException -> FormatException: bad',
        '25-11-2026 03:12:10 PM: Message : next',
      ]);
    });

    test('the entry after a stack trace starts on its own line', () async {
      await Slog.initializeSLog();
      await Slog.instance
          .summaryLog(text: 'crashed', stackTrace: '#0 main (file.dart:1)');
      await Slog.instance.summaryLog(text: 'next');

      expect(entriesOf(logFile('25-11-2026')), [
        '25-11-2026 03:12:10 PM: Message : crashed',
        '\t\tStackTrace -> #0 main (file.dart:1)',
        '25-11-2026 03:12:10 PM: Message : next',
      ]);
    });

    test('exception and stack trace together are followed by a new line',
        () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(
          tag: 'Error',
          text: 'crashed',
          exception: 'boom',
          stackTrace: '#0 main (file.dart:1)');
      await Slog.instance.summaryLog(text: 'next');

      expect(entriesOf(logFile('25-11-2026')), [
        '25-11-2026 03:12:10 PM: Error : crashed',
        '\t\tException -> boom',
        '\t\tStackTrace -> #0 main (file.dart:1)',
        '25-11-2026 03:12:10 PM: Message : next',
      ]);
    });

    test('shouldSave false writes nothing', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'console only', shouldSave: false);

      expect(entriesOf(logFile('25-11-2026')), isEmpty);
    });

    test('an entry carries the time of the call, not of the write', () async {
      await Slog.initializeSLog();
      final pending = Slog.instance.summaryLog(text: 'stamped at call');
      now = now.add(const Duration(seconds: 30));
      await pending;

      expect(entriesOf(logFile('25-11-2026')),
          ['25-11-2026 03:12:10 PM: Message : stamped at call']);
    });
  });

  group('head text', () {
    test('a new file gets its head text once, before the first entry',
        () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'first');

      final file = logFile('25-11-2026');
      final content = file.readAsStringSync();
      expect(content, startsWith('*' * 31));
      expect(content, contains('25-11-2026.log'));
      expect(content, contains('appVersion: 1.2.3\n'));
      expect(content, contains('appName: Test App\n'));
      expect(content, contains('freeSpace: 2.00 GB\n'));
      expect(headTextCount(file), 1);
      expect(entriesOf(file), ['25-11-2026 03:12:10 PM: Message : first']);
    });

    test('an entry logged right after initialization is not overwritten',
        () async {
      await Slog.initializeSLog();
      // Not awaited, like the callers in an app.
      Slog.instance.summaryLog(text: 'right after init');

      final text = await Slog.instance.getLogFileAsText;
      expect(text, startsWith('*' * 31));
      expect(text, endsWith('Message : right after init\n'));
    });

    test(
        'a file deleted while the app runs comes back with its head text '
        'and keeps the first entry', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'before delete');
      logFile('25-11-2026').deleteSync();

      await Slog.instance.summaryLog(text: 'FIRST after delete');
      await Slog.instance.summaryLog(text: 'second after delete');

      final file = logFile('25-11-2026');
      expect(headTextCount(file), 1);
      expect(entriesOf(file), [
        '25-11-2026 03:12:10 PM: Message : FIRST after delete',
        '25-11-2026 03:12:10 PM: Message : second after delete',
      ]);
    });

    test('a deleted log folder is created again', () async {
      await Slog.initializeSLog();
      logs.deleteSync(recursive: true);

      await Slog.instance.summaryLog(text: 'after folder delete');

      expect(entriesOf(logFile('25-11-2026')),
          ['25-11-2026 03:12:10 PM: Message : after folder delete']);
    });

    test('entries are kept when the head text can not be built', () async {
      mockDiskSpace((call) async =>
          throw PlatformException(code: 'unavailable', message: 'no disk'));

      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'still logged');

      final file = logFile('25-11-2026');
      expect(headTextCount(file), 0);
      expect(file.readAsStringSync(),
          '25-11-2026 03:12:10 PM: Message : still logged\n');
    });
  });

  group('many entries at once', () {
    test(
        'a burst on a missing file keeps every entry, in order, with one '
        'head text', () async {
      await Slog.initializeSLog();
      logFile('25-11-2026').deleteSync();

      final writes = <Future<void>>[
        for (var i = 0; i < 200; i++)
          Slog.instance.summaryLog(
            text: 'entry $i',
            exception: i.isEven ? 'error $i' : null,
          ),
      ];
      await Future.wait(writes);

      final file = logFile('25-11-2026');
      expect(headTextCount(file), 1);
      final entries =
          entriesOf(file).where((l) => l.contains('Message')).toList();
      expect(entries, [
        for (var i = 0; i < 200; i++)
          '25-11-2026 03:12:10 PM: Message : entry $i',
      ]);
      expect(
        entriesOf(file).where((l) => l.startsWith('\t\tException -> ')).length,
        100,
      );
    });
  });

  group('day change while the app runs', () {
    test('an entry after midnight goes to the file of the new day', () async {
      now = DateTime(2026, 11, 25, 23, 59, 58);
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'before midnight');

      now = DateTime(2026, 11, 26, 0, 0, 3);
      await Slog.instance.summaryLog(text: 'after midnight');

      expect(entriesOf(logFile('25-11-2026')),
          ['25-11-2026 11:59:58 PM: Message : before midnight']);

      final newDay = logFile('26-11-2026');
      expect(newDay.existsSync(), isTrue);
      expect(newDay.readAsStringSync(), contains('26-11-2026.log'));
      expect(headTextCount(newDay), 1);
      expect(entriesOf(newDay),
          ['26-11-2026 12:00:03 AM: Message : after midnight']);
    });

    test('entries logged around midnight each go to their own day', () async {
      now = DateTime(2026, 11, 25, 23, 59, 59);
      await Slog.initializeSLog();

      final first = Slog.instance.summaryLog(text: 'old day');
      now = DateTime(2026, 11, 26, 0, 0, 0);
      final second = Slog.instance.summaryLog(text: 'new day');
      await Future.wait([first, second]);

      expect(entriesOf(logFile('25-11-2026')),
          ['25-11-2026 11:59:59 PM: Message : old day']);
      expect(entriesOf(logFile('26-11-2026')),
          ['26-11-2026 12:00:00 AM: Message : new day']);
    });

    test('getLogFileAsText reads the file of the current day', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'day one');

      now = DateTime(2026, 11, 26, 9);
      await Slog.instance.summaryLog(text: 'day two');

      final text = await Slog.instance.getLogFileAsText;
      expect(text, contains('day two'));
      expect(text, isNot(contains('day one')));
    });
  });

  group('files left by an older version', () {
    const oldContent =
        '******************************* 25-11-2026.log *******************************\n'
        'appVersion: 1.0.0\n'
        'appName: Old App\n'
        '******************************************************************************\n'
        '\n'
        '25-11-2026 09:00:00 AM: Message : written by the old version\n';

    test('initialization keeps the existing file of today and appends to it',
        () async {
      logs.createSync(recursive: true);
      logFile('25-11-2026').writeAsStringSync(oldContent);

      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'written by the new version');

      expect(
        logFile('25-11-2026').readAsStringSync(),
        '$oldContent'
        '25-11-2026 03:12:10 PM: Message : written by the new version\n',
      );
    });

    test('initialization still removes log files older than the limit',
        () async {
      logs.createSync(recursive: true);
      for (final day in [
        '10-11-2026',
        '20-11-2026',
        '23-11-2026',
        '24-11-2026'
      ]) {
        logFile(day).writeAsStringSync('old\n');
      }

      await Slog.initializeSLog(daysToDeleteLog: 3);

      expect(logFile('10-11-2026').existsSync(), isFalse);
      expect(logFile('20-11-2026').existsSync(), isFalse);
      expect(logFile('23-11-2026').existsSync(), isTrue);
      expect(logFile('24-11-2026').existsSync(), isTrue);
      expect(logFile('25-11-2026').existsSync(), isTrue);
    });

    test('the zip folder of an earlier report is removed on initialization',
        () async {
      final zipFolder = Directory('${root.path}/New Zip')..createSync();
      File('${zipFolder.path}/logs.zip').writeAsStringSync('stale');

      await Slog.initializeSLog();

      expect(zipFolder.existsSync(), isFalse);
    });
  });

  group('callers of the log file', () {
    test('getLogFileAsText returns entries that were logged just before',
        () async {
      await Slog.initializeSLog();
      for (var i = 0; i < 20; i++) {
        Slog.instance.summaryLog(text: 'entry $i');
      }

      final text = await Slog.instance.getLogFileAsText;
      expect(text, contains('Message : entry 0\n'));
      expect(text, endsWith('Message : entry 19\n'));
    });

    test('the zip holds entries that were logged just before', () async {
      await Slog.initializeSLog();
      for (var i = 0; i < 20; i++) {
        Slog.instance.summaryLog(text: 'entry $i');
      }

      final zipPath = await Slog.instance.getLogAsZip(null);

      expect(zipPath, '${root.path}/New Zip/logs.zip');
      final archive =
          ZipDecoder().decodeBytes(File(zipPath!).readAsBytesSync());
      final zipped =
          archive.files.firstWhere((f) => f.name.endsWith('25-11-2026.log'));
      final text = String.fromCharCodes(zipped.content as List<int>);
      expect(text, contains('Message : entry 0\n'));
      expect(text, endsWith('Message : entry 19\n'));
    });

    test('a failed report is logged as a complete line', () async {
      await Slog.initializeSLog();

      // No email plugin exists in tests, so sending fails.
      await Slog.instance.sendReport(
        body: 'body',
        subject: 'subject',
        sendToEmail: 'someone@example.com',
        attachmentsPaths: null,
      );
      await Slog.instance.summaryLog(text: 'next');

      final entries = entriesOf(logFile('25-11-2026'));
      expect(entries, hasLength(2));
      expect(
          entries.first,
          startsWith(
              '25-11-2026 03:12:10 PM: Message : Exception while sending email is: '));
      expect(entries.last, '25-11-2026 03:12:10 PM: Message : next');
    });
  });

  group('initialization', () {
    test('the instance is not available before initialization', () {
      expect(() => Slog.instance, throwsA(isA<NotInitializationException>()));
    });

    test('a second initialization keeps the first one', () async {
      await Slog.initializeSLog();
      await Slog.instance.summaryLog(text: 'first');
      await Slog.initializeSLog(logFolderName: 'Other');
      await Slog.instance.summaryLog(text: 'second');

      expect(Directory('${root.path}/Other').existsSync(), isFalse);
      expect(entriesOf(logFile('25-11-2026')), hasLength(2));
    });
  });
}
