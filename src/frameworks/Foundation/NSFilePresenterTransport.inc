// One authenticated listener per presenting process. The connection represents
// the relinquishment lease, so peer exit releases it even without a finish.
static struct mine_xpc_endpoint presenterEndpoint(pid_t pid) {
    struct mine_xpc_endpoint endpoint = {0};
    int length = snprintf((char *)endpoint.address + 1, sizeof(endpoint.address) - 1,
                          "mine-filecoord-%u-%d", (unsigned)getuid(), pid);
    endpoint.length = (uint32_t)length + 1;
    return endpoint;
}

static int connectPresenter(pid_t pid) {
    struct mine_xpc_endpoint endpoint = presenterEndpoint(pid);
    int fd = mine_xpc_connect(&endpoint);
    if (fd < 0) return -1;
    struct mine_xpc_identity peer;
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || mine_xpc_peer_identity(fd, &peer) < 0) {
        int failure = errno;
        close(fd);
        errno = failure;
        return -1;
    }
    if (peer.uid != getuid() || peer.pid != pid) {
        close(fd);
        errno = EACCES;
        return -1;
    }
    return fd;
}

static void *servePresenter(void *argument) {
    int fd = (int)(intptr_t)argument;
    @autoreleasepool {
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] init];
        @try { [coordinator mineServePresenterPeer:fd]; }
        @catch (NSException *exception) { NSLog(@"File presenter transport: %@", exception.reason); }
        @finally { close(fd); [coordinator release]; }
    }
    return NULL;
}

static void *acceptPresenters(void *argument) {
    int listener = (int)(intptr_t)argument;
    for (;;) {
        int32_t pid;
        int fd = mine_xpc_accept(listener, &pid);
        if (fd < 0) { usleep(10000); continue; }
        struct mine_xpc_identity peer;
        pthread_t session;
        if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || mine_xpc_peer_identity(fd, &peer) < 0 ||
            peer.uid != getuid() || pthread_create(&session, NULL, servePresenter, (void *)(intptr_t)fd))
            close(fd);
        else
            pthread_detach(session);
    }
}

static BOOL startPresenterListener(NSError **error) {
    static pthread_mutex_t listenerMutex = PTHREAD_MUTEX_INITIALIZER;
    static pid_t owner;
    static int listener = -1;
    int failure = 0;
    pthread_mutex_lock(&listenerMutex);
    pid_t pid = getpid();
    if (owner != pid) {
        if (listener >= 0) close(listener);
        struct mine_xpc_endpoint endpoint = presenterEndpoint(pid);
        listener = mine_xpc_listen_at(&endpoint);
        if (listener < 0 || fcntl(listener, F_SETFD, FD_CLOEXEC) < 0) failure = errno;
        else {
            pthread_t thread;
            failure = pthread_create(&thread, NULL, acceptPresenters, (void *)(intptr_t)listener);
            if (!failure) pthread_detach(thread);
        }
        if (failure) {
            if (listener >= 0) close(listener);
            listener = -1;
        } else owner = pid;
    }
    pthread_mutex_unlock(&listenerMutex);
    if (failure && error) *error = coordError(failure, coordDirectory(), @"Cannot start the file presenter listener");
    return !failure;
}

static int sendPresenterMessage(int fd, NSDictionary *message) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:message
                           format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data) return EPROTO;
    if (data.length > MINE_XPC_MAX_FRAME) return EMSGSIZE;
    return mine_xpc_send(fd, data.bytes, (uint32_t)data.length) ? errno : 0;
}

static NSDictionary *receivePresenterMessage(int fd) {
    void *bytes = NULL;
    uint32_t size = 0;
    int result = mine_xpc_receive(fd, &bytes, &size);
    if (result <= 0) { if (!result) errno = ECONNRESET; return nil; }
    NSData *data = [[NSData alloc] initWithBytesNoCopy:bytes length:size freeWhenDone:YES];
    id message = [NSPropertyListSerialization propertyListWithData:data
                          options:NSPropertyListImmutable format:NULL error:NULL];
    [data release];
    if (![message isKindOfClass:NSDictionary.class]) { errno = EPROTO; return nil; }
    return message;
}

static int sendPresenterResult(int fd, NSError *error) {
    NSDictionary *result = error ?
        @{@"domain":error.domain, @"code":@(error.code), @"description":error.localizedDescription ?: @""} :
        @{@"ok":@YES};
    return sendPresenterMessage(fd, result);
}

static NSError *presenterResultError(NSDictionary *result) {
    if ([result[@"ok"] isEqual:@YES]) return nil;
    id domain = result[@"domain"], code = result[@"code"], description = result[@"description"];
    if (![domain isKindOfClass:NSString.class] || ![code isKindOfClass:NSNumber.class] ||
        ![description isKindOfClass:NSString.class]) return coordError(EPROTO, nil, nil);
    return [NSError errorWithDomain:domain code:[code integerValue]
                           userInfo:@{NSLocalizedDescriptionKey:description}];
}

static BOOL decodePresenterIntents(id entries, NSMutableArray *intents, NSMutableArray *paths) {
    if (![entries isKindOfClass:NSArray.class]) return NO;
    for (id entry in entries) {
        if (![entry isKindOfClass:NSArray.class] || [entry count] != 4) return NO;
        id path = entry[0], url = entry[1], writing = entry[2], options = entry[3];
        if (![path isKindOfClass:NSString.class] || ![path isAbsolutePath] ||
            ![url isKindOfClass:NSString.class] || ![url isAbsolutePath] ||
            ![writing isKindOfClass:NSNumber.class] || ![options isKindOfClass:NSNumber.class]) return NO;
        BOOL write = [writing boolValue];
        NSUInteger flags = [options unsignedIntegerValue];
        if (flags & ~(write ? 31UL : 15UL)) return NO;
        [intents addObject:[[[NSFileAccessIntent alloc] mineInitWithURL:[NSURL fileURLWithPath:url]
                               writing:write options:flags] autorelease]];
        [paths addObject:path];
    }
    return YES;
}

static void reacquirePresenters(NSArray *replies) {
    NSException *raised = nil;
    for (MineCoordReply *reply in replies.reverseObjectEnumerator) if (reply->reacquirer) {
        @try { reply->reacquirer(); }
        @catch (NSException *exception) { if (!raised) raised = exception; }
    }
    if (raised) @throw raised;
}

static void notifyPresenters(NSArray *notifications) {
    for (NSArray *note in notifications) {
        id<NSFilePresenter> presenter = note[0];
        NSURL *url = note[1];
        BOOL exact = [note[2] boolValue];
        queuePresenter(presenter, ^{
            if (exact && [presenter respondsToSelector:@selector(presentedItemDidChange)])
                [presenter presentedItemDidChange];
            else if (!exact && [presenter respondsToSelector:@selector(presentedSubitemDidChangeAtURL:)])
                [presenter presentedSubitemDidChangeAtURL:url];
        });
    }
}
