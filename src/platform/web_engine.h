/* SPDX-License-Identifier: MIT */
#pragma once
#include <cairo.h>

#include <webkit2/webkit2.h>
GtkWidget *mine_web_window(gboolean *accelerated);
void mine_web_configure(WebKitSettings *, uint32_t, gboolean accelerated);
int mine_web_session_main(int argc, char **argv);
cairo_surface_t *mine_web_viewport_image(cairo_surface_t *snapshot, int width, int height);
