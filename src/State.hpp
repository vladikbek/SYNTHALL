#pragma once
#include "Engine.hpp"
#import <Foundation/Foundation.h>

namespace synth {
constexpr size_t maxBytes = 40 * 1024 * 1024;
// A valid patch is self-contained. No paths, plug-in references, credentials or chat log.
NSDictionary* emptyState();
NSDictionary* parseJSON(NSData* data);
NSData* encodeJSON(id value);
NSDictionary* decode(NSDictionary* patch, Program& program, Values& values, double hostRate = 48000,
                     bool experiment = false);
NSDictionary* withValues(NSDictionary* patch, const Values& values);
bool validArtwork(NSString* data);
} // namespace synth
