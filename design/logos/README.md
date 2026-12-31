# Logos of languages and tools

The file tree shows these next to the files they stand for, 16 points wide: to say what a file is, and for nothing else. None of them is a sign of Tamu Code, and none of the projects has anything to do with it. They are trademarks of their owners, and the MIT license of this repository does not cover them.

`scripts/make-logos.sh` packs the files of this folder into `Sources/TamuCode/Window/LogoData.swift`. Run it after changing one. `scripts/bundle.sh` puts this list and `Apache-2.0.txt` into the app (`Contents/Resources`, the list as `Logos.md`), because the notices below have to go where the logos go.

## What was changed

Each file is the owner's drawing, or the copy of it in [Devicon](https://github.com/devicons/devicon) where that is given as the source, made smaller with SVGO: comments, metadata and titles removed, coordinates rounded. The empty margin around the drawing is cut off. Beyond that:

- `markdown.svg` is gray instead of black, one of the colors its designer suggests, so that one file does for light and dark mode.
- A file whose name ends in `~dark` is shown in dark mode. That of Solidity is the project's own. In those of Bash, Cypress and Rust the dark color is white, as in the white versions these projects have.

The changes were made by the Tamu Code contributors in December 2026. The changed files are under the license of the original: those of PHP, pytest, R, Ruby, SVG and Zig under their version of CC BY-SA, those of Bash under the Free Art License 1.3.

## Where they come from, and on what terms

Looked up on the owners' pages on 2026-12-31. "Not stated" means that neither a license nor a page was found that speaks of using the logo; it is used here in the way editors commonly do. "Of the repository" means that the license is that of all files where the logo is kept, and that nothing is said about the logo itself: its notice is given here in case it applies. For what comes from Devicon the notice of Devicon applies as well (see [MIT License](#mit-license)).

| File | Source | Copyright and terms |
| --- | --- | --- |
| `angular` | [angular/angular](https://github.com/angular/angular), [press kit](https://angular.dev/press-kit) | Google, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `bash` | Devicon, after [the official Bash logo](https://github.com/odb/official-bash-logo) | Copyright 2016 Free Software Foundation, designed by [ProspectOne](https://prospectone.io), [Free Art License 1.3](https://artlibre.org/licence/lal/en/) |
| `bun` | [bun.sh](https://bun.sh/press-kit) | offered in the press kit, not to be altered |
| `clojure` | Devicon | not stated |
| `cpp` | [isocpp/logos](https://github.com/isocpp/logos) | Standard C++ Foundation, [the unaltered logo may be used with any product](https://isocpp.org/home/terms-of-use) |
| `css` | [CSS-Next/logo.css](https://github.com/CSS-Next/logo.css) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `cypress` | [cypress-io/cypress](https://github.com/cypress-io/cypress) | MIT (of the repository) |
| `deno` | [denoland/docs](https://github.com/denoland/docs) | MIT (of the repository), [the mark may be used on its own as an icon](https://deno.com/brand) |
| `dotnet` | [dotnet/brand](https://github.com/dotnet/brand) | Copyright the .NET authors, ["use the illustrations and logo to represent .NET in related content"](https://github.com/dotnet/brand/blob/main/README.md) |
| `elixir` | Devicon | [allowed where it refers to Elixir](https://elixir-lang.org/trademarks/), not to be modified |
| `elm` | Devicon | not stated |
| `erlang` | [erlang/erlang-org](https://github.com/erlang/erlang-org) | [Apache-2.0](Apache-2.0.txt) (of the repository); marking files is not mentioned |
| `eslint`, `node`, `webpack` | Devicon, [nodejs.org](https://nodejs.org/en/about/branding), [webpack/media](https://github.com/webpack/media) | OpenJS Foundation, [trademark policy](https://trademark-policy.openjsf.org/); files are not mentioned |
| `fortran` | [fortran-lang.org](https://github.com/fortran-lang/fortran-lang.org) | MIT (of the repository) |
| `fsharp` | [fsharp.org](https://fsharp.org) | F# Software Foundation, [allowed unchanged](https://foundation.fsharp.org/logo), © 2012-2025 F# contributors. The [repository](https://github.com/fsharp/fsharp.org) of the site is under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) by its LICENSE and under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) by its README; the changed file here is under the latter as well. |
| `gleam` | [gleam.run](https://gleam.run/branding), [gleam-lang/website](https://github.com/gleam-lang/website) | [Apache-2.0](Apache-2.0.txt) (of the repository); marking files is not mentioned |
| `go` | [golang-samples/gopher-vector](https://github.com/golang-samples/gopher-vector) | The Go gopher was designed by [Renee French](https://reneefrench.blogspot.com/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The drawing is by [Takuya Ueda](https://x.com/tenntenn), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). |
| `godot` | [godot-website](https://github.com/godotengine/godot-website) | Godot Engine Logo, Copyright (c) 2017 Andrea Calabró, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `haskell` | Devicon | not stated |
| `html5` | [w3.org](https://www.w3.org/html/logo/) | HTML5 Logo by W3C, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |
| `javascript` | [voodootikigod/logo.js](https://github.com/voodootikigod/logo.js) | MIT |
| `jest` | [jestjs/jest](https://github.com/jestjs/jest) | MIT (of the repository) |
| `jupyter` | [jupyter/design](https://github.com/jupyter/design) | [BSD 3-Clause](#bsd-3-clause-license) (of the repository), [allowed unaltered to refer to Jupyter](https://jupyter.org/governance/trademarks/) |
| `kotlin` | [kotlinlang.org](https://kotlinlang.org), [JetBrains/kotlin-web-site](https://github.com/JetBrains/kotlin-web-site) | Kotlin Foundation, [allowed to show that a file is written in Kotlin](https://kotlinfoundation.org/guidelines/), [Apache-2.0](Apache-2.0.txt) (of the repository) |
| `lua` | Devicon, after [lua.org](https://www.lua.org/images/) | Copyright © 1998 Lua.org, graphic design by Alexandre Nakonechnyj, [any use, in its proportions](https://www.lua.org/images/) |
| `markdown` | [dcurtis/markdown-mark](https://github.com/dcurtis/markdown-mark) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/), designed by Dustin Curtis |
| `nim` | [nim-lang/assets](https://github.com/nim-lang/assets) | allowed where it does not suggest an affiliation |
| `nix` | [NixOS/branding](https://github.com/NixOS/branding) | "NixOS Logo" by [Simon Frankau](https://github.com/simon-frankau), [Tim Cuthbertson](https://github.com/timbertson) and [Daniel Baker](https://github.com/djacu) (maintained by the [NixOS Marketing Team](https://nixos.org/community/teams/marketing/)), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `nuxt` | [nuxt.com](https://nuxt.com/design-kit), [nuxt/nuxt.com](https://github.com/nuxt/nuxt.com) | MIT (of the repository), offered in the design kit |
| `ocaml` | Devicon, after [ocaml/ocaml-logo](https://github.com/ocaml/ocaml-logo) | [Unlicense](https://unlicense.org) |
| `perl` | [metacpan/perl-assets](https://github.com/metacpan/perl-assets), [perl.org](https://perl.org) | Copyright (c) 2024 Olaf Alders, the camel by [Zach Roszczewski](https://www.zachroszczewski.com), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `php` | [php.net](https://www.php.net/download-logos.php) | Copyright Colin Viebrock 1997, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `pnpm` | [pnpm.io](https://pnpm.io/logos) | MIT (of the repository) |
| `prettier` | [prettier/prettier-logo](https://github.com/prettier/prettier-logo) | MIT |
| `prisma` | [prisma/presskit](https://github.com/prisma/presskit) | offered in the press kit |
| `pug` | [pugjs/pug-logo](https://github.com/pugjs/pug-logo) | MIT |
| `pytest` | [pytest-dev/design](https://github.com/pytest-dev/design) | Copyright (c) 2016-2017 Vasily Kuznetsov and others, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `python` | Devicon, after [python.org](https://www.python.org/community/logos/) | Python Software Foundation, [allowed unaltered to refer to Python](https://www.python.org/psf/trademarks/). "Python" and the Python logos are trademarks of the Python Software Foundation. |
| `r` | [r-project.org](https://www.r-project.org/logo/) | © 2016 The R Foundation, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `rollup` | [rollup/rollup](https://github.com/rollup/rollup) | MIT (of the repository) |
| `ruby` | [ruby-lang.org](https://www.ruby-lang.org/en/about/logo/) | Copyright © 2006, Yukihiro Matsumoto, [CC BY-SA 2.5](https://creativecommons.org/licenses/by-sa/2.5/) |
| `rust` | [rust-lang.org](https://www.rust-lang.org) | Rust Foundation, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); its [trademark policy](https://rustfoundation.org/policy/rust-trademark-policy/) does not mention files |
| `scala` | Devicon | not stated |
| `solidity` | [docs.soliditylang.org](https://docs.soliditylang.org/en/latest/brand-guide.html) | The Solidity logo, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `storybook` | [storybookjs/brand](https://github.com/storybookjs/brand) | MIT |
| `svelte` | [sveltejs/branding](https://github.com/sveltejs/branding) | allowed where it does not suggest an endorsement |
| `svg` | [w3.org](https://www.w3.org/2009/08/svg-logos.html) | W3C SVG Logo, based on a design by Harvey Rayner, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| `toml` | [toml-lang/toml](https://github.com/toml-lang/toml/tree/main/logos) | MIT (of the repository) |
| `vite`, `vitest` | [vitejs/vite](https://github.com/vitejs/vite), [vitest-dev/vitest](https://github.com/vitest-dev/vitest) | MIT (of the repositories) |
| `wasm` | [web-assembly-logo](https://github.com/carlosbaraza/web-assembly-logo) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/), Carlos Baraza |
| `yarn` | [yarnpkg/assets](https://github.com/yarnpkg/assets) | Yarn, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `zig` | [ziglang/logo](https://github.com/ziglang/logo) | Zig Software Foundation, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |

The Git logo on git's files is not among these files, the app draws it: [Git Logo](https://git-scm.com/community/logos) by Jason Long, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), redrawn.

## What is not here

The owners of these ask for permission first, or forbid such a use: Apache, Astro, Crystal, Dart, Docker, GraphQL, HashiCorp (Terraform), Julia (non-commercial only), Laravel, LaTeX, Microsoft (TypeScript, C#, Playwright, PowerShell), Next.js, nginx, npm, React, Sass (non-commercial only), Symfony, Tailwind CSS, Vue and WordPress. The same goes for the Go logo; the gopher is there in its place. Oracle's page on Java could not be read. Their files have letters or a symbol of the system, in the color of the brand where that can be seen on light and dark. Do not add their logos without that permission.

## MIT License

These notices belong to the logos above whose terms are MIT, and to those that come from Devicon.

- `bash`, `clojure`, `elixir`, `elm`, `eslint`, `haskell`, `lua`, `ocaml`, `python`, `scala` (the copies in Devicon): Copyright (c) 2015 konpa
- `cypress`: Copyright (c) 2023 Cypress.io
- `deno`: Copyright (c) 2018-2024 the Deno authors
- `fortran`: Copyright (c) 2014 Cameron Eagans and Josh Branchaud, Copyright (c) 2020 fortran-lang.org Contributors
- `javascript`: Copyright (c) 2011 Christopher Williams <chris@iterativedesigns.com>
- `jest`: Copyright (c) Meta Platforms, Inc. and affiliates. Copyright Contributors to the Jest project.
- `nuxt`: Copyright (c) 2022-2023 NuxtLabs
- `pnpm`: Copyright (c) 2016-2022 Zoltan Kochan and other contributors
- `prettier`: Copyright 2017 James Long
- `pug`: Copyright (c) 2016 Pug
- `rollup`: Copyright (c) 2017 [these people](https://github.com/rollup/rollup/graphs/contributors)
- `storybook`: Copyright (c) 2017 Storybooks
- `toml`: Copyright (c) Tom Preston-Werner
- `vite`: Copyright (c) 2019-present, VoidZero Inc. and Vite contributors
- `vitest`: Copyright (c) 2021-Present VoidZero Inc. and Vitest contributors

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## BSD 3-Clause License

`jupyter`: Copyright (c) 2014, Project Jupyter. All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

- Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
- Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
- Neither the name of the {organization} nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
