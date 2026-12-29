//
// lnk_tls.h — capture the X.509 reason for a TLS failure.
//
// libcurl collapses every certificate problem into CURLE_PEER_FAILED_VERIFICATION
// (60), which is not enough to tell "expired" from "unknown CA". The verify
// callback below runs inside OpenSSL, before curl turns the result into an error
// code, so it can record the exact X509_V_ERR_* value.
//

#ifndef LNK_TLS_H
#define LNK_TLS_H

#ifdef __cplusplus
extern "C" {
#endif

// Mirrors the LNKTLSError enum in LNKResponse.h. Kept numeric and separate so
// the C part never has to include Foundation.
enum {
	LNK_TLS_NONE = 0,
	LNK_TLS_EXPIRED = 1,
	LNK_TLS_NOT_YET_VALID = 2,
	LNK_TLS_UNKNOWN_CA = 3,
	LNK_TLS_HOSTNAME_MISMATCH = 4,
	LNK_TLS_CHAIN_INCOMPLETE = 5,
	LNK_TLS_REVOKED = 6,
	LNK_TLS_OTHER = 7
};

/* Per-transfer capture slot. One per easy handle, reset at the start of each
 * request so a redirect down the same handle does not inherit an old verdict. */
typedef struct {
	int code;              /* one of LNK_TLS_*  */
	int x509_error;        /* raw X509_V_ERR_*  */
	char reason[192];      /* X509_verify_cert_error_string */
} lnk_tls_capture;

void lnk_tls_capture_reset(lnk_tls_capture *capture);

/* Map a raw X509_V_ERR_* value to the LNK_TLS_* family. */
int lnk_tls_classify(int x509_error);

/* Install the verify capture on the easy handle. Returns 0 on success. */
int lnk_tls_install(void *easy_handle, lnk_tls_capture *capture);

/* Drop the thread-local capture pointer once a transfer is torn down. */
void lnk_tls_clear_thread_capture(void);

/* True when the OpenSSL error queue holds a hostname mismatch, which
 * libcurl reports as CURLE_SSL_PEER_CERTIFICATE / 51 rather than 60. */
int lnk_tls_last_was_hostname_mismatch(void);

#ifdef __cplusplus
}
#endif

#endif
