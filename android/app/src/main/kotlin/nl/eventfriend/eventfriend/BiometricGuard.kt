package nl.eventfriend.eventfriend

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/**
 * Merkt of er een vinger of gezicht aan de telefoon is toegevoegd. Wie de
 * schermcode kent, kan dat doen en zou anders zo in Privé komen.
 *
 * Android maakt deze sleutel ongeldig zodra dat gebeurt. Er wordt verder niets
 * mee versleuteld.
 */
object BiometricGuard {
    private const val STORE = "AndroidKeyStore"
    private const val NAME = "private_unlock"

    fun remember(): Boolean = try {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        generator.init(
            KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_CBC)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_PKCS7)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
                .build()
        )
        generator.generateKey()
        true
    } catch (e: Exception) {
        // Bijvoorbeeld alleen eenvoudige gezichtsherkenning.
        false
    }

    /** Bij twijfel true: dan is de pincode nodig. */
    fun changed(): Boolean = try {
        val key = KeyStore.getInstance(STORE).apply { load(null) }.getKey(NAME, null) as SecretKey
        Cipher.getInstance("AES/CBC/PKCS7Padding").init(Cipher.ENCRYPT_MODE, key)
        false
    } catch (e: Exception) {
        // Meestal KeyPermanentlyInvalidatedException.
        true
    }
}
