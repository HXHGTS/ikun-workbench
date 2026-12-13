import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'models.dart';

class AppStorage {
  /// 旧版明文配置键：仅用于一次性迁移与兼容回退。
  static const _prefsKey = 'ikun_workbench.v2';

  /// 安全存储键（Android Keystore / Windows DPAPI 加密）。
  static const _secureKey = 'ikun_workbench.v2.secure';
  static final _secure = FlutterSecureStorage();
  static const int maxHistory = 120;

  static Database? _db;
  static late String mediaDir;

  static Future<void> init() async {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final appDir = await getApplicationSupportDirectory();
    mediaDir = p.join(appDir.path, 'komi_media');
    await Directory(mediaDir).create(recursive: true);

    final dbPath = p.join(appDir.path, 'komi_history.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            platform TEXT NOT NULL,
            model TEXT NOT NULL,
            prompt TEXT NOT NULL,
            file_path TEXT NOT NULL,
            mime TEXT NOT NULL,
            cost_text TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_hist_created ON history(created_at DESC)');
        await _createBatchTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createBatchTable(db);
        if (oldVersion < 3) {
          try {
            await db.execute(
              'ALTER TABLE batch_jobs ADD COLUMN interval_ms INTEGER NOT NULL DEFAULT 86400000',
            );
          } catch (_) {}
        }
      },
    );
  }

  static Future<WorkbenchState> loadState() async {
    // 1) 优先读安全存储（含 API Key，系统级加密）
    try {
      final raw = await _secure.read(key: _secureKey);
      if (raw != null && raw.isNotEmpty) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        return WorkbenchState.fromJsonMap(map);
      }
    } catch (_) {}

    // 2) 旧版明文配置：读到后立即迁移到安全存储，并清掉明文副本
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return WorkbenchState();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final state = WorkbenchState.fromJsonMap(map);
      try {
        await _secure.write(key: _secureKey, value: raw);
        await sp.remove(_prefsKey);
      } catch (_) {}
      return state;
    } catch (_) {
      return WorkbenchState();
    }
  }

  static Future<void> saveState(WorkbenchState state) async {
    final raw = state.toJsonString(includeKeys: true);
    try {
      await _secure.write(key: _secureKey, value: raw);
      // 成功写入安全存储后，清掉历史明文副本
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.remove(_prefsKey);
      } catch (_) {}
    } catch (_) {
      // 安全存储不可用（如测试环境 / 极端设备）时回退，保证功能不中断
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKey, raw);
    }
  }

  static Future<void> wipeAll() async {
    try {
      await _secure.delete(key: _secureKey);
    } catch (_) {}
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_prefsKey);
    await clearHistory();
  }

  static Future<String> allocMediaPath(String ext) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final cleanExt = ext.replaceAll('.', '').isEmpty ? 'png' : ext.replaceAll('.', '');
    return p.join(mediaDir, 'komi_$ts.${cleanExt}');
  }

  static Future<HistoryRecord> addHistory(MediaResult res) async {
    final db = _db!;
    final rec = HistoryRecord(
      kind: res.kind,
      platform: res.platform,
      model: res.model,
      prompt: res.prompt,
      filePath: res.filePath,
      mime: res.mime,
      costText: res.costText,
      createdAt: res.createdAt,
    );
    final id = await db.insert('history', rec.toDbMap());

    // 超限清理旧记录及对应缓存文件
    final cntRes = await db.rawQuery('SELECT COUNT(*) AS c FROM history');
    final count = (cntRes.first['c'] as num?)?.toInt() ?? 0;
    if (count > maxHistory) {
      final excess = count - maxHistory;
      final oldRows = await db.query(
        'history',
        columns: ['id', 'file_path'],
        orderBy: 'created_at ASC, id ASC',
        limit: excess,
      );
      for (final row in oldRows) {
        final oldId = row['id'] as int?;
        final fp = row['file_path'] as String?;
        if (oldId != null) await db.delete('history', where: 'id = ?', whereArgs: [oldId]);
        if (fp != null && fp.isNotEmpty) {
          try {
            final f = File(fp);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }

    return HistoryRecord(
      id: id,
      kind: rec.kind,
      platform: rec.platform,
      model: rec.model,
      prompt: rec.prompt,
      filePath: rec.filePath,
      mime: rec.mime,
      costText: rec.costText,
      createdAt: rec.createdAt,
    );
  }

  static Future<void> _createBatchTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS batch_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        job_name TEXT NOT NULL,
        platform TEXT NOT NULL,
        model TEXT NOT NULL,
        prompt TEXT NOT NULL,
        count INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        interval_ms INTEGER NOT NULL DEFAULT 86400000,
        due_at INTEGER NOT NULL,
        state TEXT NOT NULL,
        error TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_batch_due ON batch_jobs(state, due_at)');
  }

  static Future<int> addBatchJob(BatchJob job) async {
    final id = await _db!.insert('batch_jobs', job.toDbMap());
    return id;
  }

  /// 待处理任务，按到期时间升序。
  static Future<List<BatchJob>> pendingBatchJobs() async {
    final rows = await _db!.query(
      'batch_jobs',
      where: 'state = ?',
      whereArgs: ['pending'],
      orderBy: 'due_at ASC',
    );
    return rows.map(BatchJob.fromDbMap).toList();
  }

  /// 全部提交任务（含 pending / done / failed），按创建时间倒序。
  static Future<List<BatchJob>> allBatchJobs() async {
    final rows = await _db!.query('batch_jobs', orderBy: 'created_at DESC, id DESC');
    return rows.map(BatchJob.fromDbMap).toList();
  }

  static Future<void> updateBatchJob(BatchJob job) async {
    if (job.id == null) return;
    await _db!.update('batch_jobs', job.toDbMap(), where: 'id = ?', whereArgs: [job.id]);
  }

  static Future<void> deleteBatchJob(int id) async {
    await _db!.delete('batch_jobs', where: 'id = ?', whereArgs: [id]);
  }

  static Future<List<HistoryRecord>> listHistory() async {
    final db = _db!;
    final rows = await db.query('history', orderBy: 'created_at DESC, id DESC');
    return rows.map(HistoryRecord.fromDbMap).toList();
  }

  static Future<void> deleteHistoryIds(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = _db!;
    final placeholders = List.filled(ids.length, '?').join(',');
    final rows = await db.query(
      'history',
      columns: ['file_path'],
      where: 'id IN ($placeholders)',
      whereArgs: ids,
    );
    await db.delete('history', where: 'id IN ($placeholders)', whereArgs: ids);
    for (final r in rows) {
      final fp = r['file_path'] as String?;
      if (fp != null && fp.isNotEmpty) {
        try {
          final f = File(fp);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  static Future<void> clearHistory() async {
    final db = _db;
    if (db != null) {
      await db.delete('history');
    }
    final dir = Directory(mediaDir);
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        try {
          if (entity is File) await entity.delete();
        } catch (_) {}
      }
    }
  }
}
