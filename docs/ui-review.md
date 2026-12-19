# EVB Shot interface review

Reviewed the macOS app at `75920ff` using native window renders, the supplied scrolling examples, and the recording and editing workflows. The redesign keeps capture controls out of the Dock and keeps document windows available to Command-Tab. It uses AppKit, SF Symbols and the system accent. Original media and saved exports remain separate.

| Workflow | What got in the way | Change |
| --- | --- | --- |
| Start a capture | A long menu mixed recording, folders and app management. Audio required an area selection. | Separate Capture, Record and Library sections. Record Audio opens directly with both inputs off. |
| Select content | The dimension label could disappear against the desktop or outside the screen. A popup made similar window titles hard to distinguish. | Show native pixel dimensions on a contrasting badge. Allow Escape and right-click to cancel. Search window titles and app names in a list with icons and dimensions. |
| Scroll | The earlier stitcher repeated pinned edges. Feedback was limited to dimensions. | Keep the live stitched preview and shaded selection from the previous fix. Use the same floating panel and primary action as the rest of capture. |
| Record | Quality settings, inputs and actions competed for attention. Audio-only recording had no floating stop control. | Group source, video quality and inputs. Hide video controls in audio mode. Preserve the selection on denied permissions. Show a timer and Stop without dimming the screen for audio. |
| Annotate | The narrow title bar squeezed five unlabeled tools, style controls, history and three save actions together. | Give the tools a named row. Keep styles beside them, history and saving above, and zoom and dimensions below. Add editor-local shortcuts. |
| Review media | Audio had only a Play button. Video crop did not use the image crop grid. | Add an audio timeline with elapsed time and duration. Use matching crop guides and keyboard confirmation for images and video. |
| Save and return | The three save buttons looked equally prominent. Returning to a draft required finding the file outside the app. | Emphasize Save & Copy, retain separate path and save actions, list open editors and add Open Screenshot for PNGs. Settings shows the destination and can open it in Finder. |

## What stays native

The system handles camera and microphone permissions, file and folder dialogs, the custom color picker, video trimming, About, and Sparkle update dialogs. The editor owns annotation history, crop confirmation and save commands. Text fields retain native editing behavior. Video edits remain session-local. Reopening a screenshot draft reuses the existing edit history for that source path.

## Verification

The editor and media suites render native windows offscreen. They cover filtered window selection, input toggles, permission recovery, a click-through preview, light and dark editor rendering, text orientation, annotation and crop geometry, playback, save failures, draft restoration and clipboard behavior. The live recording workflow uses a real screen region, simulated camera denial and silent recording. It does not enable the camera or microphone. See the README for commands and shortcuts.
