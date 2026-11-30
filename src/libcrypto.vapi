namespace OpenSsl {
    [Compact, CCode (cname = "EVP_MD", cheader_filename = "openssl/evp.h", free_function = "")]
    public class Digest {}

    [CCode (cname = "EVP_sha256", cheader_filename = "openssl/evp.h")]
    public static unowned Digest sha256 ();

    [CCode (cname = "PKCS5_PBKDF2_HMAC", cheader_filename = "openssl/evp.h")]
    public static int pbkdf2 (string password, int password_length,
        uint8[] salt, int iterations, Digest digest, [CCode (array_length_pos = 5.9)] uint8[] key);

    [CCode (cname = "RAND_bytes", cheader_filename = "openssl/rand.h")]
    public static int random_bytes (uint8[] bytes);

    [CCode (cname = "CRYPTO_memcmp", cheader_filename = "openssl/crypto.h")]
    public static int memcmp (string left, string right, size_t length);
}
