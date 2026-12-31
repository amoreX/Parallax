# [Parallax for Mac](https://amorex.github.io/Parallax/)

Run `python3 -m http.server 8716 --bind 127.0.0.1 --directory Site` from the repository root and open [the site](http://127.0.0.1:8716/). GitHub Pages deploys this directory when it changes on main. No build step is required.

Move the pointer, drag the lens, or use the arrow keys. Escape recenters the view. With reduced motion enabled, the arrow keys move the lens without easing. The site never requests camera access.

WebGL uses depth estimates from the Mac app to displace the landscape. A Canvas fallback keeps the color reveal available without WebGL. Each landscape loads its photo and depth map on demand.

## Credits

Font licenses are in [assets/fonts](assets/fonts). The photographs are used under the [Unsplash license](https://unsplash.com/license).

- Ridge by [James Adams](https://unsplash.com/photos/jagged-rocky-mountain-peaks-at-dusk-bQy26mQvles)
- Night by [Khaled Ali](https://unsplash.com/photos/the-night-sky-is-filled-with-stars-and-the-milky-zUoFphIRgP4)
- Ember by [Bruce Chia](https://unsplash.com/photos/jagged-mountain-peaks-at-sunset-with-fiery-clouds-Mou_j-PpY2U)
