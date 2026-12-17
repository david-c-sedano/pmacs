
"In all things, no matter how small, do it with unreasonable skill. This is the difference between a master and a true master. Consider the martial arts: a master can contend with the greatest, meanwhile a true master can contend with those who are drunk. Because no task is beneath that of a true master, nor is any task easier than any other. If the task seems easier due to common sense, the true master rejects it due to the added difficulty imposed from relentless aura farming."

This is the text editor to end the careers of Vim, Neovim, Emacs, and *especially* VSCode users.

# PMACS is acronym for `Porth MACroS`
Because it uses the [Porth Programming Language](https://www.youtube.com/watch?v=8QP2fDBIxjM&list=PLpM-Dvs8t0VbMZA7wW9aR3EtBqe2kinu4) which is *ideal* for recreational programming. It is also inspired by [Tsoding's text editor](https://www.youtube.com/watch?v=2UY_Am-Q-oI&list=PLpM-Dvs8t0VZVshbPeHPculzFFBdQWIFu). Thank you TSODING for answering many of my design questions!!!

I wrote this in a single `.odin` file... the story went something like
```
> man, I wish I could just write a some kind of grammar and get syntax highlighting
> why bother will all this treesitter/lua garbage?
> heyyyy... Odin has a text editor in the standard library!! Lets just customize that and see what happens for fun!!!
```

It only has 3 dependencies, it's all vendored of course, don't need to install anything separate...
1. The Odin Programming Language vendor/standard library packages (particularly Raylib)
2. My own custom [Porth implementation](https://github.com/david-c-sedano/porth)
3. This very cool [parser generator](https://github.com/dvrd/pegasus) I found

Can you're text editor only have like 3 dependencies and be like ~2500LoC in a single file??? I didn't thing so.

# Build Instructions
If you have the odin compiler you can just do
```
odin build .
```
Hell, you can even change whatever tf you want in `PMACS.odin` and do
```
odin run .
```
to immediately see changes. Feel free to swap out constants to try out your own fonts and colors.....

NOTE: after cloning apparently you have to do
```
git submodule update --init
```
