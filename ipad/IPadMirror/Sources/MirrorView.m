#import "MirrorView.h"
#import <OpenGLES/ES2/gl.h>
#import <OpenGLES/ES2/glext.h>
#import <OpenGLES/EAGL.h>
#import <QuartzCore/CAEAGLLayer.h>
#import <QuartzCore/CADisplayLink.h>
#import <CoreVideo/CVOpenGLESTextureCache.h>

static const char *kVertexShader =
    "attribute vec4 position;\n"
    "attribute vec2 texCoord;\n"
    "varying vec2 vTexCoord;\n"
    "void main() {\n"
    "  gl_Position = position;\n"
    "  vTexCoord = texCoord;\n"
    "}\n";

static const char *kFragmentBGRA =
    "precision mediump float;\n"
    "varying vec2 vTexCoord;\n"
    "uniform sampler2D texture;\n"
    "void main() {\n"
    "  gl_FragColor = texture2D(texture, vTexCoord);\n"
    "}\n";

static const char *kFragmentNV12 =
    "precision mediump float;\n"
    "varying vec2 vTexCoord;\n"
    "uniform sampler2D SamplerY;\n"
    "uniform sampler2D SamplerUV;\n"
    "void main() {\n"
    "  float y = texture2D(SamplerY, vTexCoord).r;\n"
    "  y = (y - 0.062745) * 1.164;\n"
    "  vec2 uv = texture2D(SamplerUV, vTexCoord).ra - vec2(0.5, 0.5);\n"
    "  float r = clamp(y + 1.596 * uv.y, 0.0, 1.0);\n"
    "  float g = clamp(y - 0.392 * uv.x - 0.813 * uv.y, 0.0, 1.0);\n"
    "  float b = clamp(y + 2.017 * uv.x, 0.0, 1.0);\n"
    "  gl_FragColor = vec4(r, g, b, 1.0);\n"
    "}\n";

@implementation MirrorView {
    EAGLContext *_context;
    GLuint _framebuffer;
    GLuint _colorbuffer;
    GLuint _programBGRA;
    GLuint _programNV12;
    GLuint _positionSlotBGRA;
    GLuint _texCoordSlotBGRA;
    GLint _uniformBGRA;
    GLuint _positionSlotNV12;
    GLuint _texCoordSlotNV12;
    GLint _uniformY;
    GLint _uniformUV;
    CVOpenGLESTextureCacheRef _textureCache;
    int _backingWidth;
    int _backingHeight;
    BOOL _glReady;
    CADisplayLink *_displayLink;
    CVPixelBufferRef _pending;
    NSLock *_pendingLock;
    float _xScale;
    float _yScale;
    size_t _lastWidth;
    size_t _lastHeight;
    BOOL _didPresent;
}

+ (Class)layerClass {
    return [CAEAGLLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _pendingLock = [[NSLock alloc] init];
        _xScale = 1;
        _yScale = 1;
        self.backgroundColor = [UIColor blackColor];
        CAEAGLLayer *layer = (CAEAGLLayer *)self.layer;
        layer.opaque = YES;
        layer.drawableProperties = @{
            kEAGLDrawablePropertyRetainedBacking: @NO,
            kEAGLDrawablePropertyColorFormat: kEAGLColorFormatRGBA8
        };
        layer.contentsScale = [UIScreen mainScreen].scale;
    }
    return self;
}

- (void)dealloc {
    [self tearDownGL];
}

- (BOOL)setupGL {
    if (_glReady) return YES;

    _context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (!_context || ![EAGLContext setCurrentContext:_context]) return NO;

    [self createBuffers];
    _programBGRA = [self buildProgramWithFragment:kFragmentBGRA];
    _programNV12 = [self buildProgramWithFragment:kFragmentNV12];
    if (!_programBGRA || !_programNV12) return NO;

    _positionSlotBGRA = glGetAttribLocation(_programBGRA, "position");
    _texCoordSlotBGRA = glGetAttribLocation(_programBGRA, "texCoord");
    _uniformBGRA = glGetUniformLocation(_programBGRA, "texture");

    _positionSlotNV12 = glGetAttribLocation(_programNV12, "position");
    _texCoordSlotNV12 = glGetAttribLocation(_programNV12, "texCoord");
    _uniformY = glGetUniformLocation(_programNV12, "SamplerY");
    _uniformUV = glGetUniformLocation(_programNV12, "SamplerUV");

    CVReturn cv = CVOpenGLESTextureCacheCreate(kCFAllocatorDefault, NULL, _context, NULL, &_textureCache);
    if (cv != kCVReturnSuccess || !_textureCache) return NO;

    glDisable(GL_DEPTH_TEST);
    // Clear đen ngay để tránh màn hình trắng trước frame đầu.
    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorbuffer);
    [_context presentRenderbuffer:GL_RENDERBUFFER];

    _glReady = YES;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayLink:)];
    _displayLink.frameInterval = 1;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_glReady) return;
    [EAGLContext setCurrentContext:_context];
    [self createBuffers];
    _lastWidth = 0;
}

- (void)createBuffers {
    if (_framebuffer) {
        glDeleteFramebuffers(1, &_framebuffer);
        _framebuffer = 0;
    }
    if (_colorbuffer) {
        glDeleteRenderbuffers(1, &_colorbuffer);
        _colorbuffer = 0;
    }
    glGenFramebuffers(1, &_framebuffer);
    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glGenRenderbuffers(1, &_colorbuffer);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorbuffer);
    [_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:(CAEAGLLayer *)self.layer];
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _colorbuffer);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_backingWidth);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_backingHeight);
}

- (GLuint)compileShader:(const char *)source type:(GLenum)type {
    GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        glDeleteShader(shader);
        return 0;
    }
    return shader;
}

- (GLuint)buildProgramWithFragment:(const char *)fragmentSource {
    GLuint vs = [self compileShader:kVertexShader type:GL_VERTEX_SHADER];
    GLuint fs = [self compileShader:fragmentSource type:GL_FRAGMENT_SHADER];
    if (!vs || !fs) return 0;
    GLuint program = glCreateProgram();
    glAttachShader(program, vs);
    glAttachShader(program, fs);
    glLinkProgram(program);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) {
        glDeleteProgram(program);
        return 0;
    }
    return program;
}

- (void)flush {
    [_pendingLock lock];
    if (_pending) {
        CFRelease(_pending);
        _pending = NULL;
    }
    [_pendingLock unlock];
}

- (void)enqueuePixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (!pixelBuffer) return;
    CFRetain(pixelBuffer);
    [_pendingLock lock];
    CVPixelBufferRef old = _pending;
    _pending = pixelBuffer;
    [_pendingLock unlock];
    if (old) CFRelease(old);
}

- (void)onDisplayLink:(CADisplayLink *)link {
    (void)link;
    if (!_glReady) return;
    CVPixelBufferRef pixelBuffer = NULL;
    [_pendingLock lock];
    pixelBuffer = _pending;
    _pending = NULL;
    [_pendingLock unlock];
    if (!pixelBuffer) return;
    [self drawPixelBuffer:pixelBuffer];
    CFRelease(pixelBuffer);
}

- (void)updateScaleForWidth:(size_t)width height:(size_t)height {
    if (width == _lastWidth && height == _lastHeight) return;
    _lastWidth = width;
    _lastHeight = height;
    float viewAspect = (_backingHeight > 0) ? ((float)_backingWidth / (float)_backingHeight) : 1.0f;
    float frameAspect = (height > 0) ? ((float)width / (float)height) : 1.0f;
    _xScale = 1.0f;
    _yScale = 1.0f;
    if (frameAspect > viewAspect) {
        _yScale = viewAspect / frameAspect;
    } else {
        _xScale = frameAspect / viewAspect;
    }
}

- (void)drawPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (![EAGLContext setCurrentContext:_context]) return;
    OSType format = CVPixelBufferGetPixelFormatType(pixelBuffer);
    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    [self updateScaleForWidth:width height:height];
    CVOpenGLESTextureCacheFlush(_textureCache, 0);

    BOOL drawn = NO;
    if (format == kCVPixelFormatType_32BGRA) {
        drawn = [self drawBGRA:pixelBuffer width:width height:height];
    } else if (format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
               format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        drawn = [self drawNV12:pixelBuffer width:width height:height];
    }

    if (drawn) {
        _didPresent = YES;
    }
}

- (BOOL)drawBGRA:(CVPixelBufferRef)pixelBuffer width:(size_t)width height:(size_t)height {
    CVOpenGLESTextureRef textureRef = NULL;
    CVReturn status = CVOpenGLESTextureCacheCreateTextureFromImage(
        kCFAllocatorDefault, _textureCache, pixelBuffer, NULL,
        GL_TEXTURE_2D, GL_RGBA, (GLsizei)width, (GLsizei)height,
        GL_BGRA, GL_UNSIGNED_BYTE, 0, &textureRef);
    if (status != kCVReturnSuccess || !textureRef) return NO;

    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glViewport(0, 0, _backingWidth, _backingHeight);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glUseProgram(_programBGRA);

    GLfloat vertices[] = {
        -_xScale, -_yScale, 0, 1,
         _xScale, -_yScale, 1, 1,
        -_xScale,  _yScale, 0, 0,
         _xScale,  _yScale, 1, 0,
    };

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(CVOpenGLESTextureGetTarget(textureRef), CVOpenGLESTextureGetName(textureRef));
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glUniform1i(_uniformBGRA, 0);
    glEnableVertexAttribArray(_positionSlotBGRA);
    glEnableVertexAttribArray(_texCoordSlotBGRA);
    glVertexAttribPointer(_positionSlotBGRA, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), vertices);
    glVertexAttribPointer(_texCoordSlotBGRA, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), &vertices[2]);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorbuffer);
    [_context presentRenderbuffer:GL_RENDERBUFFER];
    CFRelease(textureRef);
    return YES;
}

- (BOOL)drawNV12:(CVPixelBufferRef)pixelBuffer width:(size_t)width height:(size_t)height {
    CVOpenGLESTextureRef lumaTexture = NULL;
    CVOpenGLESTextureRef chromaTexture = NULL;
    CVReturn status = CVOpenGLESTextureCacheCreateTextureFromImage(
        kCFAllocatorDefault, _textureCache, pixelBuffer, NULL,
        GL_TEXTURE_2D, GL_LUMINANCE, (GLsizei)width, (GLsizei)height,
        GL_LUMINANCE, GL_UNSIGNED_BYTE, 0, &lumaTexture);
    if (status != kCVReturnSuccess || !lumaTexture) return NO;

    status = CVOpenGLESTextureCacheCreateTextureFromImage(
        kCFAllocatorDefault, _textureCache, pixelBuffer, NULL,
        GL_TEXTURE_2D, GL_LUMINANCE_ALPHA, (GLsizei)(width / 2), (GLsizei)(height / 2),
        GL_LUMINANCE_ALPHA, GL_UNSIGNED_BYTE, 1, &chromaTexture);
    if (status != kCVReturnSuccess || !chromaTexture) {
        CFRelease(lumaTexture);
        return NO;
    }

    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glViewport(0, 0, _backingWidth, _backingHeight);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glUseProgram(_programNV12);

    GLfloat vertices[] = {
        -_xScale, -_yScale, 0, 1,
         _xScale, -_yScale, 1, 1,
        -_xScale,  _yScale, 0, 0,
         _xScale,  _yScale, 1, 0,
    };

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(CVOpenGLESTextureGetTarget(lumaTexture), CVOpenGLESTextureGetName(lumaTexture));
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glUniform1i(_uniformY, 0);

    glActiveTexture(GL_TEXTURE1);
    glBindTexture(CVOpenGLESTextureGetTarget(chromaTexture), CVOpenGLESTextureGetName(chromaTexture));
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glUniform1i(_uniformUV, 1);

    glEnableVertexAttribArray(_positionSlotNV12);
    glEnableVertexAttribArray(_texCoordSlotNV12);
    glVertexAttribPointer(_positionSlotNV12, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), vertices);
    glVertexAttribPointer(_texCoordSlotNV12, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), &vertices[2]);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorbuffer);
    [_context presentRenderbuffer:GL_RENDERBUFFER];
    CFRelease(lumaTexture);
    CFRelease(chromaTexture);
    return YES;
}

- (void)tearDownGL {
    [_displayLink invalidate];
    _displayLink = nil;
    [self flush];
    if (_context) [EAGLContext setCurrentContext:_context];
    if (_textureCache) {
        CFRelease(_textureCache);
        _textureCache = NULL;
    }
    if (_framebuffer) {
        glDeleteFramebuffers(1, &_framebuffer);
        _framebuffer = 0;
    }
    if (_colorbuffer) {
        glDeleteRenderbuffers(1, &_colorbuffer);
        _colorbuffer = 0;
    }
    if (_programBGRA) {
        glDeleteProgram(_programBGRA);
        _programBGRA = 0;
    }
    if (_programNV12) {
        glDeleteProgram(_programNV12);
        _programNV12 = 0;
    }
    if ([EAGLContext currentContext] == _context) {
        [EAGLContext setCurrentContext:nil];
    }
    _context = nil;
    _glReady = NO;
}

@end
