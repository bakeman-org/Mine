// SPDX-License-Identifier: MIT -- native PipeWire buffer leases, no guest FDs.
struct Capture;
struct ScreenBufferLease;
struct ScreenConnection {
    pw_thread_loop *loop=nullptr;pw_context *context=nullptr;pw_core *core=nullptr;pw_stream *stream=nullptr;pw_registry *registry=nullptr;
    pw_node *node=nullptr;pw_device *device=nullptr;
    spa_hook streamListener{},registryListener{},nodeListener{},deviceListener{};
    std::weak_ptr<Capture> owner;
    std::unordered_map<pw_buffer*,std::weak_ptr<ScreenBufferLease>> buffers;
    std::atomic<bool> running=false;
    ~ScreenConnection(){
        if(running)pw_thread_loop_stop(loop);
        if(stream){spa_hook_remove(&streamListener);pw_stream_destroy(stream);}
        if(node){spa_hook_remove(&nodeListener);pw_proxy_destroy(reinterpret_cast<pw_proxy*>(node));}
        if(device){spa_hook_remove(&deviceListener);pw_proxy_destroy(reinterpret_cast<pw_proxy*>(device));}
        if(registry){spa_hook_remove(&registryListener);pw_proxy_destroy(reinterpret_cast<pw_proxy*>(registry));}
        if(core)pw_core_disconnect(core);if(context)pw_context_destroy(context);if(loop)pw_thread_loop_destroy(loop);
    }
};
std::atomic<uint64_t> dmaReceived{},dmaLive{},dmaReleased{},dmaRequeued{},dmaFences{},dmaHandoffs{},dmaCPUMaps{};
struct ScreenBufferLease {
    std::shared_ptr<ScreenConnection> connection;
    pw_buffer *buffer=nullptr;
    int fd=-1,fence=-1;
    uint64_t size=0;
    ScreenBufferLease(){++dmaLive;}
    ~ScreenBufferLease(){
        // Holding the real dequeued PW buffer prevents producer reuse. The
        // last imported Target is retained until its GPU fence retires.
        auto c=connection;
        if(c&&c->stream&&c->running){
            const bool lock=!pw_thread_loop_in_thread(c->loop);if(lock)pw_thread_loop_lock(c->loop);
            if(buffer){c->buffers.erase(buffer);if(pw_stream_queue_buffer(c->stream,buffer)>=0)++dmaRequeued;}
            if(lock)pw_thread_loop_unlock(c->loop);
        }
        if(fence>=0)::close(fence);if(fd>=0)::close(fd);--dmaLive;++dmaReleased;
    }
};
static bool readDmaBufCPU(Snapshot &image){
    if(!image.pixels.empty())return true;
    auto lease=image.dma;
    if(!lease||image.descriptor.modifier!=DRM_FORMAT_MOD_LINEAR)return false;
    if(lease->fence>=0){pollfd wait{lease->fence,POLLIN,0};int status;do{status=poll(&wait,1,10000);}while(status<0&&errno==EINTR);if(status!=1||!(wait.revents&POLLIN))return false;}
    dma_buf_sync sync{DMA_BUF_SYNC_START|DMA_BUF_SYNC_READ};
    if(ioctl(lease->fd,DMA_BUF_IOCTL_SYNC,&sync))return false;
    void *mapping=mmap(nullptr,lease->size,PROT_READ,MAP_SHARED,lease->fd,0);
    bool okay=mapping!=MAP_FAILED;
    if(okay){
        try{
            image.pixels.resize(size_t(image.width)*image.height*4);
            for(uint32_t row=0;row<image.height;row++){
                auto*source=static_cast<uint8_t*>(mapping)+image.descriptor.offsets[0]+uint64_t(row)*image.descriptor.strides[0];
                auto*target=image.pixels.data()+size_t(row)*image.width*4;
                if(image.descriptor.format==80)std::memcpy(target,source,size_t(image.width)*4);
                else for(uint32_t x=0;x<image.width;x++){target[x*4]=source[x*4+2];target[x*4+1]=source[x*4+1];target[x*4+2]=source[x*4];target[x*4+3]=source[x*4+3];}
            }
            ++dmaCPUMaps;
        }catch(...){munmap(mapping,lease->size);sync.flags=DMA_BUF_SYNC_END|DMA_BUF_SYNC_READ;ioctl(lease->fd,DMA_BUF_IOCTL_SYNC,&sync);throw;}
        munmap(mapping,lease->size);
    }
    sync.flags=DMA_BUF_SYNC_END|DMA_BUF_SYNC_READ;if(ioctl(lease->fd,DMA_BUF_IOCTL_SYNC,&sync))okay=false;if(!okay)image.pixels.clear();return okay;
}
