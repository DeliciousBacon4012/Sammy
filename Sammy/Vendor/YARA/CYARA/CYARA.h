// The part of YARA 4.6.0 that Sammy's Swift code sees. YARA's own files are in ../libyara,
// copied unchanged from github.com/VirusTotal/yara at tag v4.6.0; the Sammy target builds
// them with the same settings defined here (see OTHER_CFLAGS).
#ifndef SAMMY_CYARA_H
#define SAMMY_CYARA_H

#ifndef HAVE_STDBOOL_H
#define HAVE_STDBOOL_H 1
#endif
#ifndef HAVE_STRLCPY
#define HAVE_STRLCPY 1
#endif
#ifndef HAVE_STRLCAT
#define HAVE_STRLCAT 1
#endif
#ifndef HAVE_MEMMEM
#define HAVE_MEMMEM 1
#endif

#include <string.h>
#include <yara.h>

#pragma clang assume_nonnull begin

/// The rule's name, like "XProtect_MACOS_ADLOAD".
static inline const char *sammy_yara_rule_identifier(const YR_RULE *rule) {
    return rule->identifier;
}

/// The rule's "description", like "MACOS.ADLOAD", or NULL if it has none.
static inline const char *_Nullable sammy_yara_rule_description(const YR_RULE *rule) {
    const YR_META *meta;
    yr_rule_metas_foreach(rule, meta) {
        if (meta->type == META_TYPE_STRING && strcmp(meta->identifier, "description") == 0) {
            return meta->string;
        }
    }
    return NULL;
}

/// How many rules report a match: all but the private ones.
static inline uint32_t sammy_yara_public_rule_count(YR_RULES *rules) {
    uint32_t count = 0;
    const YR_RULE *rule;
    yr_rules_foreach(rules, rule) {
        if (!RULE_IS_PRIVATE(rule)) {
            count++;
        }
    }
    return count;
}

#pragma clang assume_nonnull end

#endif
