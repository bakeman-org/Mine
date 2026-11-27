/* SPDX-License-Identifier: MIT */
#pragma once
#include <OpenGL/gl.h>

#define GLU_INVALID_ENUM 100900
#define GLU_INVALID_VALUE 100901
#define GLU_OUT_OF_MEMORY 100902
#define GLU_INCOMPATIBLE_GL_VERSION 100903
#define GLU_INVALID_OPERATION 100904
#define GLU_TESS_BEGIN 100100
#define GLU_TESS_VERTEX 100101
#define GLU_TESS_END 100102
#define GLU_TESS_ERROR 100103
#define GLU_TESS_EDGE_FLAG 100104
#define GLU_TESS_COMBINE 100105
#define GLU_TESS_BEGIN_DATA 100106
#define GLU_TESS_VERTEX_DATA 100107
#define GLU_TESS_END_DATA 100108
#define GLU_TESS_ERROR_DATA 100109
#define GLU_TESS_EDGE_FLAG_DATA 100110
#define GLU_TESS_COMBINE_DATA 100111
#define GLU_TESS_WINDING_ODD 100130
#define GLU_TESS_WINDING_NONZERO 100131
#define GLU_TESS_WINDING_POSITIVE 100132
#define GLU_TESS_WINDING_NEGATIVE 100133
#define GLU_TESS_WINDING_ABS_GEQ_TWO 100134
#define GLU_TESS_WINDING_RULE 100140
#define GLU_TESS_BOUNDARY_ONLY 100141
#define GLU_TESS_TOLERANCE 100142
#define GLU_TESS_MISSING_BEGIN_POLYGON 100151
#define GLU_TESS_MISSING_BEGIN_CONTOUR 100152
#define GLU_TESS_MISSING_END_POLYGON 100153
#define GLU_TESS_MISSING_END_CONTOUR 100154
#define GLU_TESS_COORD_TOO_LARGE 100155
#define GLU_TESS_NEED_COMBINE_CALLBACK 100156
#define GLU_TESS_MAX_COORD 1.0e150

typedef struct GLUtesselator GLUtesselator;
typedef void (*_GLUfuncptr)(void);

#ifdef __cplusplus
extern "C" {
#endif
const GLubyte *gluErrorString(GLenum error);
GLUtesselator *gluNewTess(void);
void gluDeleteTess(GLUtesselator *);
void gluTessBeginPolygon(GLUtesselator *, void *polygonData);
void gluTessEndPolygon(GLUtesselator *);
void gluTessBeginContour(GLUtesselator *);
void gluTessEndContour(GLUtesselator *);
void gluTessVertex(GLUtesselator *, GLdouble coordinates[3], void *vertexData);
void gluTessNormal(GLUtesselator *, GLdouble x, GLdouble y, GLdouble z);
void gluTessProperty(GLUtesselator *, GLenum property, GLdouble value);
void gluGetTessProperty(GLUtesselator *, GLenum property, GLdouble *value);
void gluTessCallback(GLUtesselator *, GLenum which, _GLUfuncptr callback);
void gluPickMatrix(GLdouble x, GLdouble y, GLdouble width, GLdouble height, const GLint viewport[4]);
#ifdef __cplusplus
}
#endif
