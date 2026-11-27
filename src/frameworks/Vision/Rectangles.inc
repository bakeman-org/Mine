/* SPDX-License-Identifier: MIT -- rectangle detection from oriented image contours. */
typedef struct { int x,y; } ContourPoint;
typedef struct { CGPoint corners[4]; double area,confidence; } RectangleCandidate;
typedef struct {
    double minimumAspect,maximumAspect,minimumSide,angleCosine;
} RectangleLimits;

static int comparePoints(const void *left,const void *right) {
    const ContourPoint *a=left,*b=right;
    return a->x!=b->x ? a->x-b->x : a->y-b->y;
}
static int pointCross(ContourPoint a,ContourPoint b,ContourPoint c) {
    return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);
}
static size_t convexHull(ContourPoint *points,size_t count,ContourPoint *hull) {
    qsort(points,count,sizeof(*points),comparePoints);
    size_t used=0;
    for(size_t i=0;i<count;i++) {
        while(used>=2&&pointCross(hull[used-2],hull[used-1],points[i])<=0)used--;
        hull[used++]=points[i];
    }
    size_t lower=used;
    for(size_t i=count-1;i>0;i--) {
        while(used>lower&&pointCross(hull[used-2],hull[used-1],points[i-1])<=0)used--;
        hull[used++]=points[i-1];
    }
    return used-1;
}
static double polygonArea(const ContourPoint *points,size_t count) {
    double sum=0;
    for(size_t i=0,j=count-1;i<count;j=i++)
        sum+=(double)points[j].x*points[i].y-(double)points[j].y*points[i].x;
    return fabs(sum)/2;
}
static BOOL candidateFromHull(ContourPoint *hull,size_t count,RectangleLimits limits,RectangleCandidate *out) {
    if(count<4)return NO;
    double originalArea=polygonArea(hull,count);
    if(originalArea<limits.minimumSide*limits.minimumSide)return NO;
    while(count>4) {
        size_t weakest=0;
        int loss=INT_MAX;
        for(size_t i=0;i<count;i++) {
            int area=abs(pointCross(hull[(i+count-1)%count],hull[i],hull[(i+1)%count]));
            if(area<loss){weakest=i;loss=area;}
        }
        memmove(hull+weakest,hull+weakest+1,(count-weakest-1)*sizeof(*hull));
        count--;
    }
    double area=polygonArea(hull,count),coverage=area/originalArea;
    if(coverage<.83)return NO;
    size_t upperLeft=0;
    double lengths[4],angle=0;
    for(size_t i=0;i<4;i++) {
        ContourPoint prev=hull[(i+3)%4],point=hull[i],next=hull[(i+1)%4];
        int ax=prev.x-point.x,ay=prev.y-point.y,bx=next.x-point.x,by=next.y-point.y;
        lengths[i]=hypot(bx,by);
        double dot=fabs((double)ax*bx+(double)ay*by)/(hypot(ax,ay)*lengths[i]);
        if(!isfinite(dot)||dot>limits.angleCosine+1e-8)return NO;
        angle=fmax(angle,dot);
        if(point.x+point.y<hull[upperLeft].x+hull[upperLeft].y)upperLeft=i;
    }
    double a=(lengths[0]+lengths[2])/2,b=(lengths[1]+lengths[3])/2;
    double small=fmin(a,b),aspect=small/fmax(a,b);
    if(small<limits.minimumSide||aspect<limits.minimumAspect||aspect>limits.maximumAspect)return NO;
    for(size_t i=0;i<4;i++) {
        ContourPoint p=hull[(upperLeft+i)%4];
        out->corners[i]=CGPointMake(p.x+.5,p.y+.5);
    }
    out->area=area;
    out->confidence=coverage*(1-.4*angle);
    return YES;
}

static size_t rectangleFlood(const uint8_t *mask,uint8_t *visited,size_t width,size_t height,
                            size_t seed,uint32_t *queue,ContourPoint *points) {
    const uint8_t value=mask[seed];
    size_t tail=1,count=0;
    queue[0]=(uint32_t)seed;visited[seed]=1;
    for(size_t head=0;head<tail;head++) {
        size_t index=queue[head],x=index%width,y=index/width;
        BOOL boundary=NO;
        const ptrdiff_t dx[]={-1,1,0,0},dy[]={0,0,-1,1};
        for(unsigned n=0;n<4;n++) {
            ptrdiff_t px=(ptrdiff_t)x+dx[n],py=(ptrdiff_t)y+dy[n];
            if(px<0||px>=(ptrdiff_t)width||py<0||py>=(ptrdiff_t)height) {boundary=YES;continue;}
            size_t neighbor=(size_t)py*width+(size_t)px;
            if(mask[neighbor]!=value){boundary=YES;continue;}
            if(!visited[neighbor]){visited[neighbor]=1;queue[tail++]=(uint32_t)neighbor;}
        }
        if(boundary)points[count++]=(ContourPoint){(int)x,(int)y};
    }
    // A page clipped by the ROI or an image background is not a closed contour.
    for(size_t i=0;i<count;i++) {
        ContourPoint p=points[i];
        if(!p.x||!p.y||p.x+1==(int)width||p.y+1==(int)height)return 0;
    }
    return count;
}

static unsigned otsuThreshold(const uint8_t *image,size_t count) {
    uint32_t histogram[256]={0};
    uint64_t sum=0;
    for(size_t i=0;i<count;i++){histogram[image[i]]++;sum+=image[i];}
    unsigned selected=0;
    double best=0;
    uint64_t lowerSum=0;
    uint32_t lowerCount=0;
    for(unsigned i=0;i<255;i++) {
        lowerCount+=histogram[i];lowerSum+=(uint64_t)i*histogram[i];
        if(!lowerCount||lowerCount==count)continue;
        double difference=(double)lowerSum/lowerCount-(double)(sum-lowerSum)/(count-lowerCount);
        double separation=(double)lowerCount*(count-lowerCount)*difference*difference;
        if(separation>best){best=separation;selected=i;}
    }
    return selected;
}
static unsigned rectangleThresholds(const uint8_t *gray,uint8_t *mask,size_t width,size_t height,
                                    unsigned mode,unsigned threshold) {
    size_t count=width*height;
    if(mode<3) {
        const unsigned limits[]={threshold,64,192};
        for(size_t i=0;i<count;i++)mask[i]=gray[i]>limits[mode];
        return 0;
    }
    memset(mask,0,count);
    for(size_t y=1;y+1<height;y++)for(size_t x=1;x+1<width;x++) {
        size_t i=y*width+x;
        unsigned dx=abs((int)gray[i+1]-gray[i-1]),dy=abs((int)gray[i+width]-gray[i-width]);
        mask[i]=dx+dy>=32;
    }
    return 1;
}
static double rectangleSimilarity(const RectangleCandidate *a,const RectangleCandidate *b) {
    double distance=0;
    for(unsigned i=0;i<4;i++)
        distance+=hypot(a->corners[i].x-b->corners[i].x,a->corners[i].y-b->corners[i].y);
    return distance/(4*sqrt(fmax(a->area,b->area)));
}
static int rankRectangles(const void *left,const void *right) {
    const RectangleCandidate *a=left,*b=right;
    double rankA=a->area*a->confidence,rankB=b->area*b->confidence;
    return (rankA<rankB)-(rankA>rankB);
}

@implementation VNDetectRectanglesRequest
+ (NSUInteger)currentRevision { return VNDetectRectanglesRequestRevision1; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSetWithIndex:VNDetectRectanglesRequestRevision1]; }
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)completion {
    if((self=[super initWithCompletionHandler:completion])) {
        _minimumAspectRatio=.5f;_maximumAspectRatio=1;_quadratureTolerance=30;
        _minimumSize=.2f;_maximumObservations=1;
    }
    return self;
}
- (NSArray<VNRectangleObservation *> *)results { return (NSArray<VNRectangleObservation *> *)[super results]; }
- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation
                    error:(NSError **)error {
    CGRect roi=self.regionOfInterest;
    RectangleLimits limits={self.minimumAspectRatio,self.maximumAspectRatio,self.minimumSize,
                            sin(self.quadratureTolerance*.017453292519943295)};
    VNConfidence minimumConfidence=self.minimumConfidence;
    NSUInteger maximumObservations=self.maximumObservations;
    if(!validROI(roi)) {fail(error,VNErrorCodeOutOfBoundsError,@"Invalid rectangle detection region");return nil;}
    if(!(limits.minimumAspect>=0&&limits.maximumAspect<=1&&limits.minimumAspect<=limits.maximumAspect&&
         limits.minimumSide>=0&&limits.minimumSide<=1&&minimumConfidence>=0&&minimumConfidence<=1&&
         self.quadratureTolerance>=0&&self.quadratureTolerance<=45)) {
        fail(error,VNErrorCodeInvalidOption,@"Invalid rectangle aspect, size, tolerance or confidence");return nil;
    }
    OSType format=CVPixelBufferGetPixelFormatType(buffer);
    if(format!=kCVPixelFormatType_32BGRA&&format!=kCVPixelFormatType_32ARGB&&
       format!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange&&format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
        fail(error,VNErrorCodeInvalidImage,@"Rectangle detection needs packed RGB or a luma plane");return nil;
    }
    BOOL rotated=orientation>=kCGImagePropertyOrientationLeftMirrored;
    size_t imageWidth=rotated?CVPixelBufferGetHeight(buffer):CVPixelBufferGetWidth(buffer);
    size_t imageHeight=rotated?CVPixelBufferGetWidth(buffer):CVPixelBufferGetHeight(buffer);
    double cropWidth=imageWidth*roi.size.width,cropHeight=imageHeight*roi.size.height;
    double scale=fmin(1,720/fmax(cropWidth,cropHeight));
    size_t width=(size_t)ceil(cropWidth*scale),height=(size_t)ceil(cropHeight*scale);
    if(width<5||height<5)return @[];
    size_t count=width*height;
    uint8_t *gray=malloc(count),*mask=malloc(count),*visited=malloc(count);
    uint32_t *queue=malloc(count*sizeof(*queue));
    ContourPoint *points=malloc(count*sizeof(*points)),*hull=malloc(2*count*sizeof(*hull));
    RectangleCandidate *candidates=NULL;
    size_t used=0,capacity=0;
    NSArray *result=nil;
    @try {
        if(!gray||!mask||!visited||!queue||!points||!hull) {
            fail(error,VNErrorCodeOutOfMemory,@"Cannot allocate rectangle detection image");return nil;
        }
        if(CVPixelBufferLockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly)) {
            fail(error,VNErrorCodeInvalidImage,@"Cannot map rectangle detection pixels");return nil;
        }
        @try {
            PixelImage image;
            ImageMapping mapping;
            if(!getPixelImage(buffer,orientation,NO,&image,error)||
               !mapImage(image,width,height,roi,VNImageCropAndScaleOptionScaleFill,&mapping,error))return nil;
            for(size_t y=0;y<height;y++) {
                if([self mineCancelled])return nil;
                for(size_t x=0;x<width;x++) {
                    double rgba[4];samplePixel(image,mapping,x,y,rgba);
                    gray[y*width+x]=(uint8_t)lround((.299*rgba[0]+.587*rgba[1]+.114*rgba[2])*255);
                }
            }
        } @finally { CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly); }
        limits.minimumSide*=fmin(imageWidth,imageHeight)*scale;
        unsigned threshold=otsuThreshold(gray,count);
        for(unsigned mode=0;mode<4;mode++) {
            unsigned edges=rectangleThresholds(gray,mask,width,height,mode,threshold);
            memset(visited,0,count);
            for(size_t i=0;i<count;i++) {
                if(i%width==0&&[self mineCancelled])return nil;
                if(visited[i]||(edges&&!mask[i]))continue;
                size_t boundary=rectangleFlood(mask,visited,width,height,i,queue,points);
                if(boundary<8)continue;
                RectangleCandidate candidate;
                if(!candidateFromHull(hull,convexHull(points,boundary,hull),limits,&candidate)||
                   candidate.confidence<minimumConfidence)continue;
                size_t duplicate=0;
                while(duplicate<used&&rectangleSimilarity(candidates+duplicate,&candidate)>.06)duplicate++;
                if(duplicate<used) {
                    if(candidate.confidence>candidates[duplicate].confidence)candidates[duplicate]=candidate;
                    continue;
                }
                if(used==capacity) {
                    capacity=capacity?capacity*2:16;
                    void *expanded=realloc(candidates,capacity*sizeof(*candidates));
                    if(!expanded){fail(error,VNErrorCodeOutOfMemory,@"Cannot store rectangle observations");return nil;}
                    candidates=expanded;
                }
                candidates[used++]=candidate;
            }
        }
        if(used>1)qsort(candidates,used,sizeof(*candidates),rankRectangles);
        if(maximumObservations&&used>maximumObservations)used=maximumObservations;
        NSMutableArray *observations=[NSMutableArray arrayWithCapacity:used];
        for(size_t i=0;i<used;i++) {
            RectangleCandidate candidate=candidates[i];
            for(unsigned j=0;j<4;j++) {
                CGPoint point=candidate.corners[j];
                candidate.corners[j]=CGPointMake(roi.origin.x+point.x/width*roi.size.width,
                    roi.origin.y+(1-point.y/height)*roi.size.height);
            }
            VNRectangleObservation *observation=[VNRectangleObservation mineObservationWithRevision:self.revision
                corners:candidate.corners confidence:candidate.confidence];
            if(observation)[observations addObject:observation];
        }
        result=[[observations copy] autorelease];
    } @finally {
        free(gray);free(mask);free(visited);free(queue);free(points);free(hull);free(candidates);
    }
    return result;
}
@end
