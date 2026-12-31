# [Parallax for Mac](https://amorex.github.io/Parallax/)

Run `python3 -m http.server 8716 --bind 127.0.0.1 --directory Site` from the repository root and open [the site](http://127.0.0.1:8716/). GitHub Pages deploys this directory when it changes on main. No build step is required.

Move the pointer, drag the lens, or use the arrow keys. Escape recenters the view. With reduced motion enabled, the arrow keys move the lens without easing. The site never requests camera access.

WebGL uses depth estimates from the Mac app to displace the landscape. A Canvas fallback keeps the color reveal available without WebGL. The download dialog offers the Mac disk image or a prompt based on [the agent installation guide](../agentinstall.md).

## Credits

Font licenses are in [assets/fonts](assets/fonts). The Ridge photo by [James Adams](https://unsplash.com/photos/bQy26mQvles) is used under the [Unsplash license](https://unsplash.com/license).
