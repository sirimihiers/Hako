#ifndef RUNNER_SOURCE_SESSIONS_H_
#define RUNNER_SOURCE_SESSIONS_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

void RegisterSourceSessions(
    flutter::MethodChannel<flutter::EncodableValue>& channel);

#endif  // RUNNER_SOURCE_SESSIONS_H_
