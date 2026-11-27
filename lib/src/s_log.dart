// ignore_for_file: empty_catches

part of '../smart_logs.dart';

class Slog {
  /// Private variables which can be used by Slog only
  static Slog? _instance;
  static const String _completeDateformat = 'dd-MM-yyyy hh:mm:ss a';
  static const String _dateformat = 'dd-MM-yyyy';
  static String _logFolderName = 'Logs';
  static String _logZipFileName = 'logs.zip';
  static String _jsonFileName = 'deviceInfo.json';
  static String _zipFolderName = 'New Zip';
  static String? _logFileName;
  static String? _zipPassword;
  static late bool _forceFullyDelete;
  static late int _daysToDeleteLog;
  static Directory? _logDirectory;

  /// Writes run one after another, so the head text of a new file can never
  /// overlap a log entry and entries keep the order they were logged in.
  static Future<void> _pendingWrite = Future<void>.value();

  /// The clock that names the log file and stamps each entry.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Forgets the initialized instance so a test can initialize Slog again.
  @visibleForTesting
  static void resetForTesting() {
    _instance = null;
    _logDirectory = null;
    _logFileName = null;
    _zipPassword = null;
    _pendingWrite = Future<void>.value();
    clock = DateTime.now;
  }

  /// Making Constructor private so it can't be instantiate from outside of this file
  Slog._();

  /// Getters
  /// Get Instance of Slog of not initialize it will through Not Initialize Exception
  static Slog get instance {
    if (_instance == null) {
      throw NotInitializationException();
    } else {
      return _instance!;
    }
  }

  ///to get current day log file as String
  Future<String> get getLogFileAsText async {
    final file = await _runExclusive(_getLogFile);
    return file?.readAsStringSync() ?? "";
  }

  /// Setters
  /// to set ForceFullyDelete that delete all logs and zips files and folders
  set setForceFullyDelete(bool value) {
    _forceFullyDelete = value;
    _deleteLogFile();
  }

  /// to set days before which logs will be deleted
  set setDaysToDeleteLog(int value) {
    _daysToDeleteLog = value;
    _deleteLogFile();
  }

  /// setting password to protect log zip file
  set setZipPassword(String value) => _zipPassword = value;

  /// Method to initialize Slog
  static Future<void> initializeSLog({
    bool forceFullyDelete = false,
    int daysToDeleteLog = 7,
    String logFolderName = 'Logs',
    String logZipFileName = 'logs.zip',
    String zipFolderName = 'New Zip',
    String jsonFileName = 'deviceInfo.json',
  }) async {
    if (_instance == null) {
      _forceFullyDelete = forceFullyDelete;
      _daysToDeleteLog = daysToDeleteLog;
      _logFolderName = logFolderName;
      _logZipFileName = logZipFileName;
      _jsonFileName = jsonFileName;
      _zipFolderName = zipFolderName;
      _logDirectory = await _getDirectory();
      _logFileName = _getLogFileName(clock());

      /// Checking for zip file if exist delete it.
      /// Uses async delete with recursive: true and a try/catch to guard
      /// against FileSystemException (errno=39 "Directory not empty") on
      /// Android when a previous session left files inside the zip folder
      /// and the OS hasn't released their handles yet.
      final zipDirectory =
      Directory('${_logDirectory!.parent.path}/$_zipFolderName');

      if (zipDirectory.existsSync()) {
        try {
          await zipDirectory.delete(recursive: true);
        } catch (e) {
          // Non-fatal: old zip folder could not be cleaned up.
          // The app must still start normally.
          if (kDebugMode) {
            print('smart_logs: failed to delete zip folder ($e). Continuing.');
          }
        }
      }

      /// initializing instance
      _instance = Slog._();
      if (_logDirectory != null) {
        /// Creates today's log file with its head text when it is missing.
        await _runExclusive(_getLogFile);
      }
      _deleteLogFile();
    }
  }

  /// method to get directory where logs file should be stored
  static Future<Directory> _getDirectory() async {
    Directory? directory = Platform.isIOS
        ? await getApplicationDocumentsDirectory()
        : await getExternalStorageDirectory();

    directory ??= await getApplicationDocumentsDirectory();

    return Directory('${directory.path}/$_logFolderName');
  }

  /// Runs [action] after every write that was requested before it.
  static Future<T> _runExclusive<T>(Future<T> Function() action) {
    final Future<T> result = _pendingWrite.then((_) => action());
    _pendingWrite = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// The log file name of [day]: its formatted date followed by .log
  static String _getLogFileName(DateTime day) {
    return "${DateFormat(_dateformat).format(day)}.log";
  }

  /// Writes the head text into a log [file] that was just created. The write
  /// is awaited, so no log entry can land in the file before its head text.
  static Future<void> _writeHeadText(File file) async {
    try {
      await file.writeAsString(await _getHeadTextOfLogFile());
    } catch (exception) {
      /// Non-fatal: the file stays usable for log entries without a head text.
      if (kDebugMode) {
        print("smart_logs: head text of the log file was not written ($exception)");
      }
    }
  }

  /// Method to get the log file of [day] (today when omitted). It creates the
  /// directory and the file when they are missing, so a log that is written
  /// after midnight goes to the file of its own day.
  static Future<File?> _getLogFile([DateTime? day]) async {
    try {
      if (!await _logDirectory!.exists()) {
        await _logDirectory!.create(recursive: true);
      }
      _logFileName = _getLogFileName(day ?? clock());
      File filePath = File("${_logDirectory?.path}/$_logFileName");
      if (!await filePath.exists()) {
        await filePath.create();
        await _writeHeadText(filePath);
      }
      return filePath;
    } catch (exception) {}
    return null;
  }

  /// Delete log file based on provided days or Force fully delete all logs
  static Future<void> _deleteLogFile() async {
    if (_logDirectory!.existsSync()) {
      final files = _logDirectory?.listSync();
      final formatedDate = DateFormat('dd-MM-yyyy');

      if ((files != null && files.length > _daysToDeleteLog)) {
        /// For loop to go through on all files
        for (var file in files) {
          final filePath = file.uri.pathSegments.last;
          final fileName = filePath.split('.').first;
          if (fileName != 'deviceInfo') {
            final differenceInDays =
                DateTime.now().difference(formatedDate.parse(fileName)).inDays;
            if (differenceInDays >= _daysToDeleteLog) {
              file.deleteSync(recursive: true);
            }
          }
        }
      } else if (_forceFullyDelete) {
        _logDirectory!.deleteSync(recursive: true);
      }
    }
  }

  /// Methed to add log into log file
  Future<void> summaryLog({
    String tag = "Message",
    required String text,
    bool shouldSave = true,
    dynamic exception,
    dynamic stackTrace,
  }) async {
    if (kDebugMode) {
      print(
          'Writing message: $text, Exception: $exception StackTrace: $stackTrace');
    }
    if (!shouldSave) return;

    /// formating data for adding before log. The time is the moment of the
    /// call, not the moment the entry reaches the file.
    final now = clock();
    var formatter = DateFormat(_completeDateformat);
    String formattedDate = formatter.format(now);

    /// Every entry ends with a line break, so the next entry starts on its
    /// own line even after an exception or a stack trace.
    String newMessage =
        "$formattedDate: $tag : $text${exception != null ? "\n\t\tException -> $exception" : ""}${stackTrace != null ? "\n\t\tStackTrace -> $stackTrace" : ""}\n";

    /// Writing the log into log file
    await _runExclusive(() async {
      final file = await _getLogFile(now);
      try {
        file?.writeAsStringSync(newMessage, mode: FileMode.append);
      } catch (exception) {
        if (exception.toString().contains("No space left on device")) {
          if (kDebugMode) {
            print("Error: Can't be logged due to insuffient storage");
          }
        }
      }
    });
  }

  /// Method to return Head of Log file which contains information about Device and App
  static Future<String> _getHeadTextOfLogFile() async {
    final headLine =
        '******************************* $_logFileName *******************************\n';
    String headText = headLine;

    final information = await _getInformationofAppAndDevice();

    /// Convertring map into define formate string
    String infromateText = '';
    information.forEach((key, value) {
      infromateText += '$key: $value\n';
    });

    headText = '$headText$infromateText';
    headText = '$headText${headLine.replaceAll(RegExp(r'.'), '*')}\n';

    return headText;
  }

  /// method to get device storage info
  static Future<double> _getDeviceStorageInMbs() async {
    return await DiskSpaceUpgrade.getFreeDiskSpace ?? 0;
  }

  /// method to return information of device and app in a map object.
  static Future<Map<String, dynamic>> _getInformationofAppAndDevice() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    final DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();
    String? osInstalled;
    String? manufacture;
    String? deviceModel;

    /// Information about APP

    /// Infromation about currently running OS whether it is iOS or Android
    if (Platform.isIOS) {
      /// Informaion about iOS
      final iosInfo = await deviceInfo.iosInfo;
      osInstalled = iosInfo.systemVersion;
      deviceModel = '${iosInfo.utsname.machine} (${iosInfo.utsname.nodename})';
    } else if (Platform.isAndroid) {
      /// Information about Android
      final androidInfo = await deviceInfo.androidInfo;
      osInstalled = androidInfo.version.release;
      deviceModel = '${androidInfo.product} ${androidInfo.model}';
      manufacture = androidInfo.manufacturer;
    }

    /// Infromation about free available space
    double diskSpace = await _getDeviceStorageInMbs();
    final freeSpaceInGB = (diskSpace / 1000).toStringAsFixed(2);

    return {
      'appVersion': packageInfo.version,
      'appName': packageInfo.appName,
      'freeSpace': '$freeSpaceInGB GB',
      'OSInstalled': osInstalled,
      'manufacture': manufacture ?? "iPhone",
      'deviceModel': deviceModel,
    };
  }

  /// Method to convert log file into zip. base on user need whether they want a protected zip or not
  Future<String?> getLogAsZip(List<String>? extraAttachmentsPaths) async {
    /// Entries that were logged just before must be in the zip.
    await _pendingWrite;

    final params = {
      'logDirectoryPath': _logDirectory!.path,
      'zipFolderName': _zipFolderName,
      'zipFileName': _logZipFileName,
      'zipPassword': _zipPassword,
      'extraAttachmentsPaths': extraAttachmentsPaths,
    };

    return await compute(_computeGetLogAsZip, params);
    // final zipEncoder = ZipFileEncoder(password: _zipPassword);

    // /// Create and store zip file if logDirectory is not null
    // if (_logDirectory != null) {
    //   final zipPath =
    //       '${_logDirectory!.parent.path}/$_zipFolderName/$_logZipFileName';
    //   zipEncoder.create(zipPath);
    //   await zipEncoder.addDirectory(_logDirectory!);
    //   try {
    //     for (final filePath in (extraAttachementsPaths ?? [])) {
    //       final file = File(filePath);
    //       if (file.existsSync()) {
    //         await zipEncoder.addFile(file);
    //       }
    //     }
    //   } catch (exception, stackTrace) {
    //     if (kDebugMode) {
    //       print('Smart_logs: $exception ==> $stackTrace');
    //     }
    //   }
    //   zipEncoder.close();
    //   return zipPath;
    // }
    // return null;
  }

  /// Method to create json file which contain only device and app information
  Future<String> getJsonFile() async {
    final zipDirectory =
    Directory('${_logDirectory!.parent.path}/$_zipFolderName');

    /// checking if zip directory not exists create one
    if (!await zipDirectory.exists()) {
      await zipDirectory.create();
    }
    final jsonFile = File('${zipDirectory.path}/$_jsonFileName');
    try {
      if (!await jsonFile.exists()) {
        await jsonFile.create();
      }
      final informationMap = await _getInformationofAppAndDevice();

      /// convert information map into json define formate
      List<String> keyValuePairs = informationMap.entries
          .map((entry) => '"${entry.key}": "${entry.value}"')
          .toList();
      String formattedJson = keyValuePairs.join(',\n');

      /// Add brackets for proper JSON format
      formattedJson = '{\n$formattedJson\n}';

      jsonFile.writeAsString(formattedJson);
    } catch (exception) {
      if (exception.toString().contains("No space left on device")) {
        if (kDebugMode) {
          print("Error: Can't create json file due to insuffient storage");
        }
      }
    }

    return jsonFile.path;
  }

  /// Method to send ZipFile as email
  Future<void> sendReport({
    required String body,
    required String subject,
    List<String>? sendToEmails,
    required String sendToEmail,
    List<String>? cc,
    List<String>? bcc,
    required List<String>? attachmentsPaths,
  }) async {
    try {
      /// Getting zipFile and JsonFile path's
      final getZipFile = await Slog.instance.getLogAsZip(attachmentsPaths);
      final getJsonFile = await Slog.instance.getJsonFile();

      /// Preparing Email
      final Email email = Email(
        body: body,
        subject: subject,
        recipients: [sendToEmail, ...sendToEmails ?? []],
        cc: cc ?? [],
        bcc: bcc ?? [],
        attachmentPaths: [
          getZipFile ?? "",
          getJsonFile,
        ],
        isHTML: false,
      );

      /// Sending email
      await FlutterEmailSender.send(email);

      // Delete zip after sending email
      // await Directory(File(getZipFile).parent.path).delete(recursive: true);

      // Delete json file after sending email
      // await File(getJsonFile).delete(recursive: true);
    } on PlatformException catch (e) {
      Slog.instance.summaryLog(text: 'Exception while sending email is: $e');
      Fluttertoast.showToast(
          msg: "can't send mail, please configure your email");
    } catch (e) {
      Slog.instance.summaryLog(text: 'Exception while sending email is: $e');
    }
  }
}

Future<String?> _computeGetLogAsZip(Map<String, dynamic> params) async {
  final String? logDirectoryPath = params['logDirectoryPath'];
  final String zipFolderName = params['zipFolderName'];
  final String zipFileName = params['zipFileName'];
  final String? zipPassword = params['zipPassword'];
  final List<String>? extraAttachmentsPaths = params['extraAttachmentsPaths'];

  final zipEncoder = ZipFileEncoder(password: zipPassword);

  if (logDirectoryPath != null) {
    final logDirectory = Directory(logDirectoryPath);
    final zipPath = '${logDirectory.parent.path}/$zipFolderName/$zipFileName';
    zipEncoder.create(zipPath);
    await zipEncoder.addDirectory(logDirectory);
    try {
      for (final filePath in (extraAttachmentsPaths ?? [])) {
        final file = File(filePath);
        if (file.existsSync()) {
          await zipEncoder.addFile(file);
        }
      }
    } catch (exception, stackTrace) {
      if (kDebugMode) {
        print('Smart_logs: $exception ==> $stackTrace');
      }
    }
    zipEncoder.close();
    return zipPath;
  }
  return null;
}