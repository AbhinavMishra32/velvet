// iOS has no curl. These are the few calls the link reader makes, answered by Apple's own networking in curl.mm.
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef struct Curl CURL; typedef int64_t curl_off_t;
typedef enum { CURLE_OK = 0, CURLE_FAILED_INIT = 2, CURLE_WRITE_ERROR = 23, CURLE_ABORTED_BY_CALLBACK = 42, CURLE_RECV_ERROR = 56 } CURLcode;
typedef int CURLoption; typedef int CURLINFO;
enum { CURLOPT_URL, CURLOPT_FOLLOWLOCATION, CURLOPT_MAXREDIRS, CURLOPT_PROTOCOLS_STR, CURLOPT_REDIR_PROTOCOLS_STR, CURLOPT_RANGE, CURLOPT_USERAGENT, CURLOPT_NOSIGNAL, CURLOPT_CONNECTTIMEOUT, CURLOPT_BUFFERSIZE, CURLOPT_HEADERFUNCTION, CURLOPT_HEADERDATA, CURLOPT_WRITEFUNCTION, CURLOPT_WRITEDATA, CURLOPT_NOPROGRESS, CURLOPT_XFERINFODATA, CURLOPT_XFERINFOFUNCTION };
enum { CURLINFO_EFFECTIVE_URL };
#define CURL_GLOBAL_DEFAULT 3
CURLcode curl_global_init(long); CURL *curl_easy_init(void); CURLcode curl_easy_setopt(CURL *, CURLoption, ...); CURLcode curl_easy_perform(CURL *); CURLcode curl_easy_getinfo(CURL *, CURLINFO, ...); void curl_easy_cleanup(CURL *);
