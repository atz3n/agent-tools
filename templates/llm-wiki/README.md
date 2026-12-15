# LLM Wiki Template

A template for an LLM-assisted knowledge base: an idea file you hand to any coding agent, plus the wiki spec and conventions it should maintain.

Copy the `llm-wiki` folder somewhere new and run this prompt there — use a strong model for the setup and for adding content; a lighter one is fine for querying. Replace `__YOUR_WIKI_USE_CASE__` with your use case.

```
Read wiki.md (Karpathy's idea for a personal wiki) and spec.md (Google's specification for a standardized format) in the current folder, and use them to create only the structure and basic file/folder setup for a __YOUR_WIKI_USE_CASE__ wiki. Do not fill in any content; just set up the framework according to Karpathy's concept and follow the Google specification.
```

Then drop new material into `raw/` and tell the LLM to file it:

```
I've put a new document in the raw folder. Add it to the wiki.
```

`wiki.md` is copied from Karpathy's [gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f); `spec.md` from Google's OKF [spec](https://github.com/GoogleCloudPlatform/knowledge-catalog/blob/main/okf/SPEC.md).
