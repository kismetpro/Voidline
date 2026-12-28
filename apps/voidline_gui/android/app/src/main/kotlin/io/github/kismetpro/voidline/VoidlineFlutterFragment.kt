package io.github.kismetpro.voidline

import android.content.Context
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.engine.FlutterEngine

/** Owns an engine whose JNI plugins are configured before its Dart entrypoint runs. */
class VoidlineFlutterFragment : FlutterFragment() {
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        FlutterEngine(context, flutterEngineFlags.toTypedArray(), false, shouldRestoreAndSaveState())

    // A provided engine otherwise outlives the Fragment by default. Preserve
    // the original new-engine lifetime, including plugin detach and restoration.
    override fun shouldDestroyEngineWithHost(): Boolean = true
}
