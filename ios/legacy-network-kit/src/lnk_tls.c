//
// lnk_tls.c — see lnk_tls.h.
//
// Why a thread-local capture pointer instead of SSL_CTX ex_data:
// OpenSSL 3.x exposes no public way to walk X509_STORE_CTX -> SSL_CTX, and the
// verify callback runs synchronously inside the same thread that called
// curl_easy_perform on the multi handle. One TLS handshake is in progress per
// capture slot at a time, so a thread-local pointer is exact rather than racy.
//

#include "lnk_tls.h"

#include <string.h>
#include <stdio.h>
#include <pthread.h>

#include <curl/curl.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509_vfy.h>
#include <openssl/err.h>

// armv7 on iOS before 9 has no thread-local storage ("thread-local storage is
// not supported for the current target"), so the per-thread capture pointer
// lives in a pthread key instead of a __thread variable.
static pthread_key_t g_capture_key;
static pthread_once_t g_capture_once = PTHREAD_ONCE_INIT;

static void lnk_capture_key_init(void)
{
	pthread_key_create(&g_capture_key, NULL);
}

static void lnk_capture_set(lnk_tls_capture *capture)
{
	pthread_once(&g_capture_once, lnk_capture_key_init);
	pthread_setspecific(g_capture_key, capture);
}

static lnk_tls_capture *lnk_capture_get(void)
{
	pthread_once(&g_capture_once, lnk_capture_key_init);
	return (lnk_tls_capture *)pthread_getspecific(g_capture_key);
}

void lnk_tls_capture_reset(lnk_tls_capture *capture)
{
	if (!capture)
		return;
	capture->code = LNK_TLS_NONE;
	capture->x509_error = 0;
	capture->reason[0] = '\0';
}

int lnk_tls_classify(int x509_error)
{
	switch (x509_error) {
	case X509_V_ERR_CERT_HAS_EXPIRED:
	case X509_V_ERR_CRL_HAS_EXPIRED:
		return LNK_TLS_EXPIRED;
	case X509_V_ERR_CERT_NOT_YET_VALID:
	case X509_V_ERR_CRL_NOT_YET_VALID:
		return LNK_TLS_NOT_YET_VALID;
	case X509_V_ERR_DEPTH_ZERO_SELF_SIGNED_CERT:
	case X509_V_ERR_SELF_SIGNED_CERT_IN_CHAIN:
	case X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT:
	case X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT_LOCALLY:
	case X509_V_ERR_UNABLE_TO_VERIFY_LEAF_SIGNATURE:
	case X509_V_ERR_CERT_UNTRUSTED:
		return LNK_TLS_UNKNOWN_CA;
	case X509_V_ERR_HOSTNAME_MISMATCH:
	case X509_V_ERR_EMAIL_MISMATCH:
	case X509_V_ERR_IP_ADDRESS_MISMATCH:
		return LNK_TLS_HOSTNAME_MISMATCH;
	case X509_V_ERR_CERT_REVOKED:
		return LNK_TLS_REVOKED;
	case X509_V_ERR_CERT_CHAIN_TOO_LONG:
	case X509_V_ERR_INVALID_CA:
		return LNK_TLS_CHAIN_INCOMPLETE;
	default:
		return LNK_TLS_OTHER;
	}
}

// Record the verdict, then still return 0 so the handshake fails.
// This callback observes; it must never let a bad certificate through.
static int lnk_verify_callback(int preverify_ok, X509_STORE_CTX *ctx)
{
	if (preverify_ok)
		return 1;

	lnk_tls_capture *capture = lnk_capture_get();
	if (capture) {
		int err = X509_STORE_CTX_get_error(ctx);
		capture->x509_error = err;
		capture->code = lnk_tls_classify(err);
		const char *text = X509_verify_cert_error_string(err);
		if (text) {
			strncpy(capture->reason, text, sizeof(capture->reason) - 1);
			capture->reason[sizeof(capture->reason) - 1] = '\0';
		}
	}

	return 0;
}

// curl hands the freshly created SSL_CTX here (CURLOPT_SSL_CTX_FUNCTION).
static CURLcode lnk_ssl_ctx_callback(CURL *curl, void *ssl_ctx_ptr, void *userptr)
{
	SSL_CTX *ssl_ctx = (SSL_CTX *)ssl_ctx_ptr;
	lnk_tls_capture *capture = (lnk_tls_capture *)userptr;

	(void)curl;
	if (!ssl_ctx)
		return CURLE_ABORTED_BY_CALLBACK;

	// publish the capture for the verify callback that runs later in this thread
	lnk_capture_set(capture);

	SSL_CTX_set_verify(ssl_ctx, SSL_VERIFY_PEER, lnk_verify_callback);

	return CURLE_OK;
}

// Called by the client once the transfer finishes, so a later transfer on the
// same thread cannot see a stale pointer.
void lnk_tls_clear_thread_capture(void)
{
	lnk_capture_set(NULL);
}

int lnk_tls_install(void *easy_handle, lnk_tls_capture *capture)
{
	CURL *easy = (CURL *)easy_handle;
	if (!easy || !capture)
		return -1;

	lnk_tls_capture_reset(capture);

	if (curl_easy_setopt(easy, CURLOPT_SSL_CTX_FUNCTION, lnk_ssl_ctx_callback) != CURLE_OK)
		return -1;
	if (curl_easy_setopt(easy, CURLOPT_SSL_CTX_DATA, capture) != CURLE_OK)
		return -1;

	return 0;
}

int lnk_tls_last_was_hostname_mismatch(void)
{
	unsigned long e = ERR_peek_last_error();
	if (e == 0)
		return 0;
	const char *reason = ERR_reason_error_string(e);
	if (reason && strstr(reason, "hostname mismatch"))
		return 1;
	return 0;
}
