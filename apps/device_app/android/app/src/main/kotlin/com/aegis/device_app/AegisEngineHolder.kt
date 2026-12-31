package com.aegis.device_app

import io.flutter.embedding.engine.FlutterEngine

/**
 * Holds the live Flutter engine so the native background engine (SyncService)
 * can hand vault commands to the Dart layer, which owns the vault decryption
 * key. Set by MainActivity when the engine is created.
 */
object AegisEngineHolder {
    @Volatile
    var engine: FlutterEngine? = null
}