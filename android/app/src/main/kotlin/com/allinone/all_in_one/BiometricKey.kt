package com.allinone.all_in_one

import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties

/**
 * Platform channel exposing a single, fingerprint-bound secret used as the
 * biometric half of the vault's 2FA.
 *
 * Design:
 *  - A single app-wide AndroidKeyStore **HMAC-SHA256** key (alias
 *    [KEY_ALIAS]), created with `setUserAuthenticationRequired(true)`. It can
 *    only be used after a fresh strong-biometric authentication via
 *    [BiometricPrompt] + [BiometricPrompt.CryptoObject].
 *  - `getBioSecret` prompts for the fingerprint and, on success, returns
 *    `HMAC(key, LABEL)`. Because HMAC is deterministic, this yields the **same**
 *    32 bytes on every unlock — a stable secret that only materialises behind a
 *    live fingerprint. That stability is what lets the same value feed HKDF at
 *    register time and at every later login.
 *  - A single alias (not one-per-space) means the number of spaces is never
 *    revealed by the keystore.
 *
 * Note: the key uses the default `setInvalidatedByBiometricEnrollment(true)`,
 * so enrolling a new fingerprint invalidates it. Combined with the vault's
 * no-recovery policy this means data becomes unrecoverable if biometrics are
 * re-enrolled — an intentional strength/robustness tradeoff.
 */
class BiometricKey(private val activity: FragmentActivity) {

    companion object {
        const val CHANNEL = "all_in_one/biometric_key"
        private const val KEY_ALIAS = "vault_bio_hmac_v1"
        private const val KEYSTORE = "AndroidKeyStore"
        private val LABEL = "all-in-one/vault/biosecret/v1".toByteArray(Charsets.UTF_8)
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(isAvailable())
            "getBioSecret" -> getBioSecret(call, result)
            else -> result.notImplemented()
        }
    }

    private fun isAvailable(): Boolean {
        val can = BiometricManager.from(activity)
            .canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        return can == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }

        val builder = KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_SIGN)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
        // Require a fresh biometric auth for every use.
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG,
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(-1)
        }
        val kg = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_HMAC_SHA256, KEYSTORE,
        )
        kg.init(builder.build())
        return kg.generateKey()
    }

    private fun deleteKey() {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        if (ks.containsAlias(KEY_ALIAS)) ks.deleteEntry(KEY_ALIAS)
    }

    /**
     * Return an HMAC [Mac] initialised with the fingerprint-bound key.
     *
     * If the key has been permanently invalidated (fingerprints re-enrolled)
     * and [recreateOnInvalidation] is set, delete the dead key and regenerate
     * it. This is only safe for **registration**: old protected spaces are
     * already unrecoverable once the key is invalidated (documented, intentional),
     * but without regenerating, even creating a brand-new space would fail
     * forever — the user could neither log in nor register without wiping app
     * data. Login/changePassword pass `false` so an invalidated key surfaces as
     * `key_invalidated` instead of silently minting a key that can't open them.
     */
    private fun initMac(recreateOnInvalidation: Boolean): Mac {
        return try {
            Mac.getInstance("HmacSHA256").apply { init(getOrCreateKey()) }
        } catch (e: android.security.keystore.KeyPermanentlyInvalidatedException) {
            if (!recreateOnInvalidation) throw e
            deleteKey()
            Mac.getInstance("HmacSHA256").apply { init(getOrCreateKey()) }
        }
    }

    private fun getBioSecret(call: MethodCall, result: MethodChannel.Result) {
        val recreateOnInvalidation = call.argument<Boolean>("recreateOnInvalidation") ?: false
        val mac: Mac
        try {
            mac = initMac(recreateOnInvalidation)
        } catch (e: android.security.keystore.KeyPermanentlyInvalidatedException) {
            // Biometrics changed -> key gone. Surface a distinct error so the
            // Dart side can explain that the vault is no longer accessible.
            result.error("key_invalidated", e.message, null)
            return
        } catch (e: Exception) {
            result.error("key_error", e.message, null)
            return
        }

        val prompt = BiometricPrompt(
            activity,
            ContextCompat.getMainExecutor(activity),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationError(code: Int, msg: CharSequence) {
                    result.error("auth_error", msg.toString(), code)
                }

                override fun onAuthenticationFailed() {
                    // Non-terminal (e.g. unrecognised finger); prompt stays up.
                }

                override fun onAuthenticationSucceeded(
                    r: BiometricPrompt.AuthenticationResult,
                ) {
                    try {
                        val authedMac = r.cryptoObject?.mac ?: mac
                        result.success(authedMac.doFinal(LABEL))
                    } catch (e: Exception) {
                        result.error("mac_error", e.message, null)
                    }
                }
            },
        )

        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Unlock space")
            .setSubtitle("Confirm your fingerprint")
            .setNegativeButtonText("Cancel")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .build()

        prompt.authenticate(info, BiometricPrompt.CryptoObject(mac))
    }
}
