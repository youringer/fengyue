# LegacyNetworkKit.mk — include this from any Theos application Makefile.
#
#   LNK_ROOT = ../LegacyNetworkKit
#   include $(LNK_ROOT)/LegacyNetworkKit.mk
#
#   MyApp_FILES    += $(LNK_FILES)
#   MyApp_CFLAGS   += $(LNK_CFLAGS)
#   MyApp_LDFLAGS  += $(LNK_LDFLAGS)
#
# The library ships its own OpenSSL 3.5.8, libcurl 8.23 and zlib 1.3.2 as armv7
# static archives, so the app needs no extra dylib at runtime.

ifeq ($(LNK_ROOT),)
$(error LNK_ROOT must be set before including LegacyNetworkKit.mk)
endif

LNK_SRC    = $(LNK_ROOT)/src
LNK_INC    = $(LNK_ROOT)/include
LNK_PRE    = $(LNK_ROOT)/prebuilt
LNK_LIBDIR = $(LNK_PRE)/lib/armv7

LNK_FILES = \
	$(LNK_SRC)/LNKClient.m \
	$(LNK_SRC)/LNKRequest.m \
	$(LNK_SRC)/LNKResponse.m \
	$(LNK_SRC)/LNKTask.m \
	$(LNK_SRC)/LNKMediaStream.m \
	$(LNK_SRC)/lnk_tls.c

# prebuilt/include is the parent of openssl/ and zlib/, so <openssl/ssl.h> and
# <zlib.h> both resolve from it. curl's headers sit one level deeper.
LNK_CFLAGS = -fobjc-arc \
	-I$(LNK_INC) \
	-I$(LNK_SRC) \
	-I$(LNK_PRE)/include \
	-I$(LNK_PRE)/include/curl

# Explicit topology order (dependents before their dependencies). No
# libtool -static merge is used, so this order is what resolves the symbols.
LNK_LDFLAGS = -L$(LNK_LIBDIR) -lcurl -lssl -lcrypto -lz

# The CA bundle must be copied into the app bundle as a resource. Phony target
# the caller can depend on, kept here so every app shares one definition.
LNK_CA_BUNDLE = $(LNK_ROOT)/resources/ca-bundle.crt
