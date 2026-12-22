package com.vaultmind.vaultmind

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle

/**
 * Un segreto negli appunti, e la promessa di toglierlo.
 *
 * Fino alla 7.4 lo faceva Dart: dopo 45 secondi rileggeva gli appunti e, se
 * c'era ancora la password, li svuotava. Ma da Android 10 un'app che non e' in
 * primo piano gli appunti non li puo' LEGGERE, e chi copia una password va
 * subito in un'altra app: la rilettura tornava vuota, il confronto falliva, e
 * la password restava li' (pentest del 22/12/2026). Scrivere invece e'
 * permesso anche da dietro.
 */
object Appunti {
    private val orologio = Handler(Looper.getMainLooper())
    private var inAttesa: Runnable? = null

    fun copia(ctx: Context, testo: String, secondi: Int) {
        val app = ctx.applicationContext
        val appunti = app.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText("VaultMind", testo)
        // La tastiera e l'anteprima di sistema mostrano pallini invece della
        // password. E' ClipDescription.EXTRA_IS_SENSITIVE, che come costante
        // esiste da Android 13; la chiave si puo' scrivere anche prima.
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        appunti.setPrimaryClip(clip)

        annulla()
        val r = Runnable { svuota(appunti, testo) }
        inAttesa = r
        orologio.postDelayed(r, secondi * 1000L)
    }

    /** Negli appunti c'e' altro, copiato da noi: lo svuotamento non serve piu'. */
    fun annulla() {
        inAttesa?.let { orologio.removeCallbacks(it) }
        inAttesa = null
    }

    /**
     * Se si riesce a leggere, si svuota solo se c'e' ancora il nostro segreto.
     * Se non si riesce (siamo in secondo piano) si svuota comunque: al peggio
     * si perde un testo copiato da meno di un minuto, contro una password che
     * resta a disposizione di chiunque.
     */
    private fun svuota(appunti: ClipboardManager, testo: String) {
        inAttesa = null
        try {
            val attuale = try {
                appunti.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()
            } catch (e: Exception) {
                null
            }
            if (attuale != null && attuale != testo) return
            if (Build.VERSION.SDK_INT >= 28) appunti.clearPrimaryClip()
            else appunti.setPrimaryClip(ClipData.newPlainText("", ""))
        } catch (e: Exception) {
            // Un produttore che lo vieta non deve far cadere l'app.
        }
    }
}
