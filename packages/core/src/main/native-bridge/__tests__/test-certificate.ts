/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/**
 * A self-signed certificate for tests, without its key, which was thrown away.
 * The certificate generator of the proxy does not run under the test
 * environment, so the tests use this one.
 */
export const testCertificate = [
  "-----BEGIN CERTIFICATE-----",
  "MIICCzCCAbICCQChNJmtNp86SDAKBggqhkjOPQQDAjAUMRIwEAYDVQQDDAlsb2Nh",
  "bGhvc3QwHhcNMjYxMjEyMTk1OTQyWhcNMzYxMjA5MTk1OTQyWjAUMRIwEAYDVQQD",
  "DAlsb2NhbGhvc3QwggFLMIIBAwYHKoZIzj0CATCB9wIBATAsBgcqhkjOPQEBAiEA",
  "/////wAAAAEAAAAAAAAAAAAAAAD///////////////8wWwQg/////wAAAAEAAAAA",
  "AAAAAAAAAAD///////////////wEIFrGNdiqOpPns+u9VXaYhrxlHQawzFOw9jvO",
  "PD4n0mBLAxUAxJ02CIbnBJNqZnjhE50mt4GffpAEQQRrF9Hy4SxCR/i85uVjpEDy",
  "dwN9gS3rM6D0oTlF2JjClk/jQuL+Gn+bjufrSnwPnhYrzjNXazFezsu2QGg3v1H1",
  "AiEA/////wAAAAD//////////7zm+q2nF56E87nKwvxjJVECAQEDQgAEDTn8mVoe",
  "TFUHkLke74+/5A5QFsqr1n9OCXf+Uo/N6U5BN+R4jJPDiHcZW+cNfLJkCpwpKIe7",
  "7G5KF8KcR3K4jzAKBggqhkjOPQQDAgNHADBEAiBbTCGtQQXNOBrq7j+k3HOK5ai1",
  "z8F9xvMUZ1c55T2ZOQIgcso38Fjf1L5rz2vX06MJ2bN3p6E8EQD/OQAosi9y/Vs=",
  "-----END CERTIFICATE-----",
  "",
].join("\n");

/** `openssl x509 -noout -fingerprint -sha256` of the certificate, in lowercase hex. */
export const testCertificateSha256 = "806b25de4838abeb0af76c607fdc98c99241c0181f4778dfc56f23cf416a967d";
