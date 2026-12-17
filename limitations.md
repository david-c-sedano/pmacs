
I wanted to write this file kind of as a TODO for the next major update of PMACS
or perhaps an entirely new text editor
This is also here as a Disclaimer. PMACS although extravagant on the surface is ridiculously minimal
not counting dependencies (Porth and Pegasus) or whatever is in `plugin` it's well under 3000 lines of code and the entirety of it is in a single file.
It's definitely usable but keep in mind that PMACS is a work in progress so performance issues and bugs (even crashes!) are to be expected. HOPEFULLY they are not too serious

# Odin's text editor kind of sucks for this purpose
Writing input boxes is really annoying, because people want multiline editing, undo/redo... like sheesh bro. Odin has what I wanna describe as a "~1000 LoC text editing engine" in the *standard library* (insane btw) but it is probably inappropriate for an EMACS killer.
* each undo is effectively a full buffer snapshot. Fine for small input fields, really bad for a 100MiB file. RAM will explode.
* Moving the cursor is like, O(n). Imagine being at the end of a 1 million character file, and making the CPU churn through 1 million characters to move the cursor left. Probably not as bad as the pointer-chasing, malloc fiesta that is most enterprise software written in Java, but still a big yikes.

The solution would be to write a completely new "text editing engine" that is disgustingly optimized. Now that I at least have a version of PMACS, I can write it knowing what kind of functionality I need to expose, which is incredibly valuable because I hate solving problems that do not immediately exist.

The only problem is that PMACS is written under this assumption that the text is contiguous. I will probably need some kind of tree-like structure so that getting byte count and offsets of the text remain juicy O(log n) operations. Hopefully the API remains the same, or at least very similar to Odin's text editor API.

# parsing is ridiculously slow the way I've written it
Having successfully written a compiler, I always thought parser generators were the most useless things in existance and it's a great travesty that CS academia takes them so seriously. I have been proven wrong though because having configurable syntax highlighting is this problem of not knowing what you are parsing at compile time. This is where regular expressions and formal grammars excel, actually.

That being said, you want to be able to do parsing like 100+ frames a second, which I currently cannot do. PMACS currently enforces a 1000 line window around the cursor and only that text is parsed, highlighted, and shaded. If you have a very, very, very long multiline string, it may not be highlighted properly.

You want it so that edits dont warrant an entire reparse - in other words - incremental parsing. But like... why not just do better memoization? Like I feel like you should just be able to run the parser on the file over and over again like a caveman, but there is this system for memoization that just stores all the computations and the result is very, very fast. This is the benefit of "reinventing the wheel" is that you can design a wheel specifically for your use case and NOT contribute to this toppling tower of abstraction by using Tree Sitter. 

I wanna say Pegasus supports incremental parsing actually, but the documentation/examples are kind of iffy. I also want to explore this problem myself for fun and write my own parser generator for PMACS, believe me, recreational programming was always the goal.

# EMACS Lisp was bad, but Porth is not much better
I wanna make this very clear: Porth is an incredibly serious statically typed compiled programming language, not an embedded symbolic computer with an "environment". Unfortunately, it's also like 2 steps away from assembly which is not very accessible. Im trying to recreate this idea that TempleOS had where you are able to use a compiled language almost like an interpreter, and that language is usable to configure your software even at runtime if desired. 

Screw your Json/TOML we use native x86 machine code. Luckily I never really intended to use PORTH directly, I just wanted some kind of IR and Runtime system that was reasonable (not bytecode!) and text-based so I could treat compilers like a string-in-string-out problem. I will probably have some kind of preprocessor that at least lets you write expressions and function calls so that no one has a stroke when reading each other's configs.

# saving some of these resources for later
https://conf.researchr.org/details/sle-2017/sle-2017-papers/16/Incremental-Packrat-Parsing
https://people.seas.harvard.edu/~chong/abstracts/YedidiaC2021.html
https://github.com/cdacamar/fredbuf

# DISCLAIMER
Again, PMACS is WIP but that doesn't mean it's unusable or at least I hope not. Unless you are willing to accept these limitations for now, just treat it as a cool experiment and perhaps one day you will be able to do generational aura farming at like, 1000fps.
