// This packer owns its structured-message protocol. Prism is tokenizer-only.
(globalThis as typeof globalThis&{Prism?:{manual:boolean;disableWorkerMessageHandler:boolean}}).Prism={manual:true,disableWorkerMessageHandler:true};
export {};
