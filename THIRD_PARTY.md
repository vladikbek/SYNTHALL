# Third-party notices

The [MIT license](LICENSE) covers the SYNTHALL source. Dependencies retain their own licenses.

| Component | Use | License and source |
| --- | --- | --- |
| VST 3 SDK 3.8.1 | Plug-in interfaces, host and validator | [Steinberg MIT license](https://github.com/steinbergmedia/vst3sdk/blob/3cdf9ca5d1f5b1b21e0a86832aa4abe55607bd96/LICENSE.txt) |
| CPython 3.14.11 | Private helper with a static interpreter and a selection of standard library modules | [Python license and notices](https://docs.python.org/3.14/license.html) |
| Onest | Local interface typeface | [SIL Open Font License 1.1](resources/Onest-LICENSE.txt), [font source](https://github.com/google/fonts/tree/main/ofl/onest) |

The bundle contains the SDK notice, the Python license, the Python third-party notices and the Onest license in `Contents/Resources`. The helper uses a custom selection of built-in modules and omits the interactive shell, package installer and site packages. It loads an isolated standard library archive. The SDK, interpreter sources and developer tools are fetched or supplied at build time.

Codex CLI is installed separately. ChatGPT and GPT Image are optional services from OpenAI. A service subscription is separate from this software license. The screenshots include cover art generated with GPT Image. The offline compatibility fixtures stay in the test host.

VST is a trademark of Steinberg Media Technologies GmbH, registered in Europe and other countries. SYNTHALL is an independent project. Product names identify compatible technologies.
