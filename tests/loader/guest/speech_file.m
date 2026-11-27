/* SPDX-License-Identifier: MIT */
#import <Speech/Speech.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <string.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "line %d: %s\n", __LINE__, #c); return 1; } } while (0)

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc == 2 || argc == 3);
        BOOL unavailable = !strcmp(argv[1], "--unavailable");
        NSLocale *english = [[[NSLocale alloc] initWithLocaleIdentifier:@"en_US"] autorelease];
        NSLocale *french = [[[NSLocale alloc] initWithLocaleIdentifier:@"fr_FR"] autorelease];
        SFSpeechRecognizer *recognizer = [[[SFSpeechRecognizer alloc] initWithLocale:english] autorelease];
        CHECK(recognizer && recognizer.available == !unavailable);
        CHECK(recognizer.supportsOnDeviceRecognition == !unavailable);
        CHECK(([[[SFSpeechRecognizer alloc] initWithLocale:french] autorelease] == nil));
        CHECK([SFSpeechRecognizer supportedLocales].count == (unavailable ? 0 : 1));
        recognizer.queue = [[[NSOperationQueue alloc] init] autorelease];

        NSURL *URL = unavailable ? [NSURL fileURLWithPath:@"/missing/speech.wav"]
            : [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        SFSpeechURLRecognitionRequest *request = [[[SFSpeechURLRecognitionRequest alloc] initWithURL:URL] autorelease];
        request.shouldReportPartialResults = NO;
        request.requiresOnDeviceRecognition = YES;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block SFSpeechRecognitionResult *received = nil;
        __block NSError *problem = nil;
        SFSpeechRecognitionTask *task = [recognizer recognitionTaskWithRequest:request
              resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
            received = [result retain];
            problem = [error retain];
            dispatch_semaphore_signal(done);
        }];
        CHECK(task && dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0);
        CHECK(task.state == SFSpeechRecognitionTaskStateCompleted && !task.cancelled);
        if (unavailable) {
            CHECK(!received && problem && [task.error isEqual:problem]);
        } else {
            if (problem) fprintf(stderr, "%s\n", problem.localizedDescription.UTF8String);
            CHECK(received.isFinal && !problem);
            SFTranscription *text = received.bestTranscription;
            CHECK(text && text.segments.count && [received.transcriptions.firstObject isEqual:text]);
            if (argc == 3) CHECK([text.formattedString isEqualToString:[NSString stringWithUTF8String:argv[2]]]);
            double last = -1;
            for (SFTranscriptionSegment *word in text.segments) {
                CHECK(word.timestamp >= last && word.duration > 0);
                CHECK(word.confidence >= 0 && word.confidence <= 1);
                CHECK([word.substring isEqualToString:[text.formattedString substringWithRange:word.substringRange]]);
                last = word.timestamp;
            }
            printf("transcript: %s (%lu timed words)\n", text.formattedString.UTF8String,
                   (unsigned long)text.segments.count);
        }
        [received release];
        [problem release];
        received = nil;
        problem = nil;

        recognizer.queue.suspended = YES;
        task = [recognizer recognitionTaskWithRequest:request
              resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
            received = [result retain];
            problem = [error retain];
            dispatch_semaphore_signal(done);
        }];
        [task cancel];
        recognizer.queue.suspended = NO;
        CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0);
        CHECK(!received && problem && task.cancelled && task.state == SFSpeechRecognitionTaskStateCompleted);
        [problem release];
        dispatch_release(done);
        puts("Speech file recognition and task contracts passed");
    }
    return 0;
}
