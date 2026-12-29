# Grow: watch one organism grow, live
Double-click `Grow.app`. One closed skin of living cells, from about 40 cells to 1.25 million, only by cell division. The law is that of the finished skin (../skin/old/law.sh); every life is another individual.
Keys: drag to turn, scroll to come closer, space holds the life, n begins a new one, + and - change the speed (up to 8 times), c gives the camera back, f full screen, h hides the line of text.
The body lives on one thread, the eye looks on another, so the view stays smooth while a big body takes longer to renew itself.
`./build.sh` builds it (shaders are read from this folder, so the folder has to stay). Without a window: `Grow.app/Contents/MacOS/Grow test=60 every=10 out=DIR [speed=8] [body=FILE.body]`.
Not there yet: it stops growing at 1.25 million cells; dying cells open windows, but the body does not yet renew itself for ever.
