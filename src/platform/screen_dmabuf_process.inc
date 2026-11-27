// SPDX-License-Identifier: MIT -- a real DMA-BUF remains owned by a dequeued PW buffer.
bool processDmaBuf(Capture &owner,pw_buffer *buffer,const spa_meta_header *header){
    auto*b=buffer->buffer;auto &data=b->datas[0];
    if(!data.chunk||data.fd<0||!(owner.video.flags&SPA_VIDEO_FLAG_MODIFIER)||
       owner.video.modifier!=DRM_FORMAT_MOD_LINEAR||
       (owner.video.format!=SPA_VIDEO_FORMAT_BGRA&&owner.video.format!=SPA_VIDEO_FORMAT_RGBA)){
        owner.fail(MINE_CAPTURE_UNSUPPORTED,"The DMA-BUF source layout was not negotiated for direct import");return false;
    }
    // Explicit syncobj timeline buffers require their two syncobj descriptors;
    // this first slice negotiates reservation sync_file and never ignores them.
    if(spa_buffer_find_meta_data(b,SPA_META_SyncTimeline,sizeof(spa_meta_sync_timeline))){owner.fail(MINE_CAPTURE_UNSUPPORTED,"PipeWire explicit syncobj timelines are not implemented");return false;}
    uint32_t width=owner.video.size.width,height=owner.video.size.height,x=0,y=0;
    if(auto*crop=static_cast<spa_meta_region*>(spa_buffer_find_meta_data(b,SPA_META_VideoCrop,sizeof(spa_meta_region)));crop&&spa_meta_region_is_valid(crop)){
        if(crop->region.position.x<0||crop->region.position.y<0||uint64_t(crop->region.position.x)+crop->region.size.width>width||uint64_t(crop->region.position.y)+crop->region.size.height>height){owner.fail(MINE_CAPTURE_INVALID,"Invalid DMA-BUF crop");return false;}
        x=crop->region.position.x;y=crop->region.position.y;width=crop->region.size.width;height=crop->region.size.height;
    }
    if(data.chunk->stride<=0||uint64_t(data.chunk->stride)<uint64_t(owner.video.size.width)*4){owner.fail(MINE_CAPTURE_INVALID,"DMA-BUF stride must be positive");return false;}
    off_t objectSize=lseek(data.fd,0,SEEK_END);if(objectSize<=0){owner.fail(MINE_CAPTURE_UNSUPPORTED,"DMA-BUF object size unavailable");return false;}
    uint64_t offset=uint64_t(data.mapoffset)+data.chunk->offset+uint64_t(y)*data.chunk->stride+uint64_t(x)*4;
    if(!width||!height||offset>UINT32_MAX||offset+uint64_t(height-1)*data.chunk->stride+uint64_t(width)*4>uint64_t(objectSize)){
        owner.fail(MINE_CAPTURE_INVALID,"DMA-BUF plane span exceeds its real allocation");return false;
    }
    int64_t pts=header&&header->pts>=0?header->pts:now();
    {std::lock_guard lock(owner.mutex);int64_t minimum=owner.request.max_rate_numerator?int64_t(uint64_t(owner.request.max_rate_denominator)*1000000000/owner.request.max_rate_numerator):0;
        if(owner.lastPTS!=INT64_MIN&&pts<owner.lastPTS+minimum&&!(header&&header->flags&SPA_META_HEADER_FLAG_DISCONT)){++owner.stats.dropped;return false;}}
    auto lease=std::make_shared<ScreenBufferLease>();lease->connection=owner.connection;lease->fd=fcntl(data.fd,F_DUPFD_CLOEXEC,0);lease->size=objectSize;
    if(lease->fd<0){owner.fail(MINE_CAPTURE_IO,"Cannot retain DMA-BUF fd");return false;}
    dma_buf_export_sync_file acquire{};acquire.flags=DMA_BUF_SYNC_READ;acquire.fd=-1;
    if(ioctl(lease->fd,DMA_BUF_IOCTL_EXPORT_SYNC_FILE,&acquire)){owner.fail(MINE_CAPTURE_UNSUPPORTED,"DMA-BUF producer reservation fence cannot be exported");return false;}
    lease->fence=acquire.fd;++dmaFences;
    auto image=std::make_shared<Snapshot>();image->width=width;image->height=height;image->pts=pts;image->flags=header?header->flags:0;image->dma=lease;
    if(owner.video.framerate.num)image->duration=int64_t(uint64_t(owner.video.framerate.denom)*1000000000/owner.video.framerate.num);
    auto&view=image->descriptor;view.width=width;view.height=height;view.format=owner.video.format==SPA_VIDEO_FORMAT_BGRA?80:70;
    view.render_major=owner.sourceRenderMajor;view.render_minor=owner.sourceRenderMinor;view.memory_plane_count=1;view.fd=lease->fd;view.object_size=lease->size;view.modifier=owner.video.modifier;
    view.offsets[0]=offset;view.strides[0]=data.chunk->stride;view.flags=1;view.acquire_sync_fd=lease->fence;
    {std::lock_guard lock(owner.mutex);
        if(owner.request.discards_late){owner.stats.dropped+=owner.queue.size();owner.queue.clear();}
        if(owner.queue.size()>=64){owner.error=MINE_CAPTURE_IO;owner.message="The DMA-BUF consumer did not drain its frame queue";return false;}
        owner.connection->buffers[buffer]=lease;owner.queue.push_back(image);lease->buffer=buffer;owner.ready=true;owner.lastPTS=pts;++owner.stats.received;++dmaReceived;
    }
    owner.wake();return true;
}
