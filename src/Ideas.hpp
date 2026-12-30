#pragma once
#import <Foundation/Foundation.h>
#include <array>

namespace ideas {
// Weights favor common production roles without letting the largest drum and
// bass collections crowd out the others. No sample library is indexed at runtime.
struct Family {
    const char *noun, *icon, *group, *adjectives;
    unsigned weight;
};
constexpr Family pool[]{
    {"bass", "waveform", "low", "Rolling|Deep|Rubber|Acid|Analog|Reese|Round|Sliding|Dirty", 12},
    {"growl", "waveform.path.ecg", "low", "Dubstep|Metallic|Filter|Vowel|FM|Neuro", 6},
    {"808", "speaker.wave.2", "low", "Gliding|Soft|Distorted|Long|Clipped", 5},
    {"keys", "pianokeys", "keyboard", "80s|Glass|Felt|Velvet|Lo-fi|Suitcase|Tape|Dusty|Neon", 11},
    {"stab", "square.stack.3d.up", "keyboard", "Piano|Rave|House|Organ|Chord|Brass|Garage", 7},
    {"pad", "circle.hexagongrid", "air", "Tape|Choir|Hazy|Shimmer|Warm|Frosted|Vocal|Ocean|Analog", 10},
    {"choir", "person.3", "air", "Soft|Velvet|Distant|Airy|Tape|Gothic", 4},
    {"lead", "bolt.horizontal", "lead", "Saw|Portamento|Festival|Nasal|Square|80s|Sync|Acid", 9},
    {"pluck", "sparkles", "pluck", "Glass|Muted|Elastic|Crystal|FM|Harp|Bamboo|Steel", 7},
    {"guitar", "guitars", "strings", "Nylon|Muted|Surf|Clean|Dream|Electric|Funk", 8},
    {"strings", "tuningfork", "strings", "Chamber|Cinema|Disco|Bowed|Tremolo|Pizzicato", 5},
    {"brass", "music.note", "winds", "Synth|Soft|Bright|Muted|Funk|Disco", 5},
    {"flute", "wind", "winds", "Bamboo|Breathy|Airy|Pan|Wooden", 3},
    {"kick", "circle.circle", "drums", "Punchy|Techno|Garage|Sub|Hard|Tight", 6},
    {"snare", "line.3.horizontal.decrease", "drums", "Gated|Tight|Acoustic|Noise|Industrial", 5},
    {"bell", "bell", "pluck", "Church|Ice|FM|Soft|Tubular|Silver", 4},
    {"texture", "aqi.medium", "texture", "Granular|Vinyl|Water|Digital|Velvet|Crystal", 4},
};

inline NSArray<NSDictionary*>* draw() {
    static NSArray* previous = nil;
    NSMutableArray* result = [NSMutableArray array];
    NSMutableSet* groups = [NSMutableSet set];
    NSMutableSet* prefixes = [NSMutableSet set];
    while (result.count < 3) {
        unsigned total = 0;
        for (const auto& row : pool)
            if (![groups containsObject:@(row.group)]) total += row.weight;
        int choice = int(arc4random_uniform(total));
        for (const auto& row : pool) {
            if ([groups containsObject:@(row.group)]) continue;
            choice -= int(row.weight);
            if (choice >= 0) continue;
            NSArray* options = [@(row.adjectives) componentsSeparatedByString:@"|"];
            NSUInteger start = arc4random_uniform(uint32_t(options.count));
            for (NSUInteger i = 0; i < options.count; ++i) {
                NSString* prefix = options[(start + i) % options.count];
                if ([prefixes containsObject:prefix]) continue;
                NSString* title = [NSString stringWithFormat:@"%@ %@", prefix, @(row.noun)];
                if ([previous containsObject:title]) continue;
                [result addObject:@{
                    @"title" : title,
                    @"prompt" : title,
                    @"icon" : @(row.icon),
                    @"group" : @(row.group)
                }];
                [groups addObject:@(row.group)];
                [prefixes addObject:prefix];
                break;
            }
            break;
        }
    }
    previous = [result valueForKey:@"title"];
    return result.copy;
}
} // namespace ideas
