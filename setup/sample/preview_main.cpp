#include "PreviewApp.h"
#include "ClassicUI.h"
#include "ResourceView.h"
extern void registerGeneratedResources();
struct BeigeSamplePreview : PreviewApp {
    BeigeSamplePreview() {
        registerGeneratedResources();
        rootView = LoadViewFromResource(128);
    }
};
PreviewApp* createPreviewApp() { return new BeigeSamplePreview(); }
void destroyPreviewApp(PreviewApp* app) { delete app; }
