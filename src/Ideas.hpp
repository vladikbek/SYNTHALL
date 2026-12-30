#pragma once
#import <Foundation/Foundation.h>
#include <array>

namespace ideas {
// Weights favor common production roles without letting the largest drum and
// bass collections crowd out the others. No sample library is indexed at runtime.
struct Family {
    const char *noun, *icon, *group, *adjectives, *brief;
    unsigned weight;
};
constexpr Family pool[]{
    {"bass", "waveform", "low", "Rolling|Deep|Rubber|Acid|Analog|Reese|Round|Sliding|Dirty",
     "Keep the sub centered and map movement to the wheel.", 12},
    {"growl", "waveform.path.ecg", "low", "Dubstep|Metallic|Filter|Vowel|FM|Neuro",
     "Keep a strong fundamental and let the wheel shift the formants.", 6},
    {"808", "speaker.wave.2", "low", "Gliding|Soft|Distorted|Long|Clipped",
     "Give it a pitch drop, a clean sub and adjustable glide.", 5},
    {"keys", "pianokeys", "keyboard", "80s|Glass|Felt|Velvet|Lo-fi|Suitcase|Tape|Dusty|Neon",
     "Use velocity for the strike and the wheel for tremolo.", 11},
    {"stab", "square.stack.3d.up", "keyboard", "Piano|Rave|House|Organ|Chord|Brass|Garage",
     "Give each note a short punch and a controllable tail.", 7},
    {"pad", "circle.hexagongrid", "air", "Tape|Choir|Hazy|Shimmer|Warm|Frosted|Vocal|Ocean|Analog",
     "Add slow stereo movement and let the wheel change the tone.", 10},
    {"choir", "person.3", "air", "Soft|Velvet|Distant|Airy|Tape|Gothic",
     "Build vowel formants with detuned layers. Map the wheel to vowel color.", 4},
    {"lead", "bolt.horizontal", "lead", "Saw|Portamento|Festival|Nasal|Square|80s|Sync|Acid",
     "Make legato expressive and put vibrato on the wheel.", 9},
    {"pluck", "sparkles", "pluck", "Glass|Muted|Elastic|Crystal|FM|Harp|Bamboo|Steel",
     "Keep the first few milliseconds articulate and vary brightness with velocity.", 7},
    {"guitar", "guitars", "strings", "Nylon|Muted|Surf|Clean|Dream|Electric|Funk",
     "Use a picked transient, realistic body resonance and a touch of string noise.", 8},
    {"strings", "tuningfork", "strings", "Chamber|Cinema|Disco|Bowed|Tremolo|Pizzicato",
     "Build layered strings and let the mod wheel control intensity.", 5},
    {"brass", "music.note", "winds", "Synth|Soft|Bright|Muted|Funk|Disco",
     "Make the attack respond to velocity and add breath with the wheel.", 5},
    {"flute", "wind", "winds", "Bamboo|Breathy|Airy|Pan|Wooden",
     "Create a breathy attack and a stable note with subtle vibrato.", 3},
    {"kick", "circle.circle", "drums", "Punchy|Techno|Garage|Sub|Hard|Tight",
     "Shape a short transient over a pitch envelope. Keep it centered.", 6},
    {"snare", "line.3.horizontal.decrease", "drums", "Gated|Tight|Acoustic|Noise|Industrial",
     "Blend a tuned body with a crisp noise layer and an adjustable decay.", 5},
    {"bell", "bell", "pluck", "Church|Ice|FM|Soft|Tubular|Silver",
     "Layer inharmonic partials with separate decay times.", 4},
    {"texture", "aqi.medium", "texture", "Granular|Vinyl|Water|Digital|Velvet|Crystal",
     "Make a playable pitched texture with movement across the stereo field.", 4},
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
                NSString* prompt =
                    [NSString stringWithFormat:@"Make a playable %@ sound. %@", title, @(row.brief)];
                [result addObject:@{
                    @"title" : title,
                    @"prompt" : prompt,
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
