// 自動生成: node scripts/meeting-models-pin.mjs（手で直さない）
// 決めた理由: docs/decisions/2026-11-11_meeting-advisor.md「依存の追加で守ること」

extension MeetingModel {
    /// このモデルの固定（Hugging Face の revision と全ファイルの SHA-256）
    public var pin: ModelPin {
        switch self {
        case .diarizerOffline:
            ModelPin(
                repo: "FluidInference/speaker-diarization-coreml",
                revision: "df2625ac79a7ac6b65ad868fee6d80f320da4232",
                publishedAt: "2026-09-19T22:27:27.000Z",
                localDirectory: "fluidaudio/speaker-diarization",
                files: [
                    ModelFile(path: "Embedding.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "8d6706436639b53830b4dbe8aaf9c9a843f7f582d63e16f3cb8bb7c6ccd58682"),
                    ModelFile(path: "Embedding.mlmodelc/coremldata.bin", size: 704, sha256: "4a705bac27d151d9642f37609296042a15602a42253039e0921dc9e75da7e004"),
                    ModelFile(path: "Embedding.mlmodelc/metadata.json", size: 2818, sha256: "1854371eb6b438fb8aeac96afb45c999af7902581c06afdfcd7ff3cb1ce66be5"),
                    ModelFile(path: "Embedding.mlmodelc/model.mil", size: 78432, sha256: "22fa958aef72a561c21f874a07cbdcd30fdf40ee961c0bc2fb67c119273b46d3"),
                    ModelFile(path: "Embedding.mlmodelc/weights/weight.bin", size: 13412288, sha256: "99356b2985b8d43880a657024d941d450b38820451ccff903f76ed4e52d1868b"),
                    ModelFile(path: "FBank.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "0e8bd3a8b82ac123580989f490e4d9245127c535857630b543311268accc3f0a"),
                    ModelFile(path: "FBank.mlmodelc/coremldata.bin", size: 853, sha256: "57ac436bb0671cbb5527a339134d695f752eb77f7a18966b93c6835335595759"),
                    ModelFile(path: "FBank.mlmodelc/metadata.json", size: 3409, sha256: "2623785f5d186893b82d01e84aa33a7704ef763c3309e02055f22dc9d871ce9a"),
                    ModelFile(path: "FBank.mlmodelc/model.mil", size: 15667, sha256: "27aaeb21569e81bdbe2eef87789f50a37cfea800039bd134448a9417de2f30ed"),
                    ModelFile(path: "FBank.mlmodelc/weights/weight.bin", size: 1776896, sha256: "9e83fdd3ea78064b078069e4d9141603c61c47a27fd19e7e3142ff7476f8db36"),
                    ModelFile(path: "PldaRho.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "8940ea6044dbcbefa22da8cc41e0b485e1fb5ed89aecaf37c6e0c483a97ddcd7"),
                    ModelFile(path: "PldaRho.mlmodelc/coremldata.bin", size: 763, sha256: "4d9741477f721c79b09fcdfe455110c4b7d4272e2de3496bf1729d966d3ee418"),
                    ModelFile(path: "PldaRho.mlmodelc/metadata.json", size: 2749, sha256: "b314cf25a93e46b4076883a6f5a2f8848b73c3851bd9d36074d067f35a1c7945"),
                    ModelFile(path: "PldaRho.mlmodelc/model.mil", size: 7613, sha256: "83aee2e5310d19b5f202aea97d07a0e12102556d1b32ef3ed08b36f7f9725041"),
                    ModelFile(path: "PldaRho.mlmodelc/weights/weight.bin", size: 200192, sha256: "80f7d229202636d372428c90596f11a91545f07da77259f07153aaf225914a36"),
                    ModelFile(path: "Segmentation.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "64265f8e7ad41a5f68d630c15288c2499cca5892ad49e20096819cdeac004cdb"),
                    ModelFile(path: "Segmentation.mlmodelc/coremldata.bin", size: 812, sha256: "ea51481b8bd3e496ad3cf16f066ddaa37f20e8772eaac76b3393c28de20e06bc"),
                    ModelFile(path: "Segmentation.mlmodelc/metadata.json", size: 3410, sha256: "88dbf0b07208fe142e1729c2b4c974ad3599fcb2ae5d5f18fce782b225384124"),
                    ModelFile(path: "Segmentation.mlmodelc/model.mil", size: 43063, sha256: "d37e4ce30b406a6b34f765f769b9baed3178cc0c2b2e299c641daa43a052dd3f"),
                    ModelFile(path: "Segmentation.mlmodelc/weights/weight.bin", size: 5959360, sha256: "c3189a64946c75bc24fcb98afe89ad78c52bdbadfdf65e857fb1b81e2cc9fbb2"),
                    ModelFile(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
                    ModelFile(path: "plda-parameters.json", size: 89416, sha256: "38ee28d4269c076cef254ee760bbd811f0738a92e0f01f9699ad372828c5de8f"),
                    ModelFile(path: "provenance.json", size: 10048, sha256: "0353430db062715c411ba32e66cb435b9caee2662bccdb298f9e5d1bae760872"),
                    ModelFile(path: "xvector-transform.json", size: 177499, sha256: "f7cd5cc16e63e2d89db052a23018ecfc47a311998ed1e9e39838fbac65048688"),
                ],
                markers: [
                    ModelMarker(path: ".fluidaudio-revision", contents: "df2625ac79a7ac6b65ad868fee6d80f320da4232"),
                ]
            )
        case .diarizerOnline:
            ModelPin(
                repo: "FluidInference/speaker-diarization-coreml",
                revision: "df2625ac79a7ac6b65ad868fee6d80f320da4232",
                publishedAt: "2026-09-19T22:27:27.000Z",
                localDirectory: "speaker-diarization",
                files: [
                    ModelFile(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
                    ModelFile(path: "plda-parameters.json", size: 89416, sha256: "38ee28d4269c076cef254ee760bbd811f0738a92e0f01f9699ad372828c5de8f"),
                    ModelFile(path: "provenance.json", size: 10048, sha256: "0353430db062715c411ba32e66cb435b9caee2662bccdb298f9e5d1bae760872"),
                    ModelFile(path: "pyannote_segmentation.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "b379db0541b35344a34bb7540783ae704c11599bbed5aa8bbbda11c20ad215ee"),
                    ModelFile(path: "pyannote_segmentation.mlmodelc/coremldata.bin", size: 316, sha256: "4a450ea1b053b9eb7eef0cab6971018076600840c7e246d064e7c5387f456c98"),
                    ModelFile(path: "pyannote_segmentation.mlmodelc/metadata.json", size: 1763, sha256: "44e1fa36d6abafacf688beccad99f7569394248d8bb41545829997c67668c08c"),
                    ModelFile(path: "pyannote_segmentation.mlmodelc/model.mil", size: 29490, sha256: "97f2dec6f83e80bf4247b98e13c2dde19f92c05820ef08068bbf554488d70bdd"),
                    ModelFile(path: "pyannote_segmentation.mlmodelc/weights/weight.bin", size: 5734720, sha256: "0266f4ad4d843ecf31ef9220ad6b80616b3ec64a4404b64f3ea0371554e236ec"),
                    ModelFile(path: "wespeaker_v2.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "d2b1fcde6121aea3ff0e14c1dc50d09dacb0314a2e89156353c31804230a422f"),
                    ModelFile(path: "wespeaker_v2.mlmodelc/coremldata.bin", size: 359, sha256: "6feb2472a71fa9d8a84020c85206138a4f6261c565c9884bf518d59dd5838da7"),
                    ModelFile(path: "wespeaker_v2.mlmodelc/metadata.json", size: 2738, sha256: "ddc4858b4051254098015cd0b97080149839d697faf7b036f933190e70b26758"),
                    ModelFile(path: "wespeaker_v2.mlmodelc/model.mil", size: 706900, sha256: "2850f775d6ba659f01f616fed77ce6a45a25de3eb7e4bf3a4b07b658be4e13dd"),
                    ModelFile(path: "wespeaker_v2.mlmodelc/weights/weight.bin", size: 7243904, sha256: "34004f6798d35cad7071e2fdc67e63faaa782f53697e1cb49bcb452cf81ae151"),
                    ModelFile(path: "xvector-transform.json", size: 177499, sha256: "f7cd5cc16e63e2d89db052a23018ecfc47a311998ed1e9e39838fbac65048688"),
                ],
                markers: [
                    ModelMarker(path: ".fluidaudio-revision", contents: "df2625ac79a7ac6b65ad868fee6d80f320da4232"),
                ]
            )
        case .vad:
            ModelPin(
                repo: "FluidInference/silero-vad-coreml",
                revision: "b419383c55c110e2c9271fa6ee0ea83d03c70d96",
                publishedAt: "2026-06-23T18:07:49.000Z",
                localDirectory: "fluidaudio/silero-vad",
                files: [
                    ModelFile(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
                    ModelFile(path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "8067594eb3126ab8318af507f0c00cabfed40d5fedb8a0ee5075dd02e903d909"),
                    ModelFile(path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin", size: 625, sha256: "7db35a4fd995222a7fb0129713473b15d1462572ab4a2e5e4d56bcaad9e40f41"),
                    ModelFile(path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/metadata.json", size: 3335, sha256: "2740be542c611e1ba358e1849b4e265c65cdf0b17192767e1e5de86a31ac94d6"),
                    ModelFile(path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/model.mil", size: 176918, sha256: "c6a9d1bf22d413265da0a07a1d14151c3ea2fad296b3aa5859275b33ef1c3270"),
                    ModelFile(path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/weights/weight.bin", size: 882304, sha256: "53ecc8b5081146140ab654c89109cf001f2183abddd7a2411c5081feeffff063"),
                ],
                markers: [
                ]
            )
        case .localVqe:
            ModelPin(
                repo: "FluidInference/localvqe-coreml",
                revision: "4205430781c240397073d6f7bf676fb4c732fc12",
                publishedAt: "2026-09-25T18:48:07.000Z",
                localDirectory: "fluidaudio/localvqe",
                files: [
                    ModelFile(path: "config.json", size: 64, sha256: "bb9f716bbabcca2956caecef50d0990621f1f1cb3680e8fc52336d04af295dc0"),
                    ModelFile(path: "localvqe-v1.3-4.8M-256ms.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "a0e97d957f54c9a144993bfbb9d3d8320def9de35a77844e20fbf0703fa461c6"),
                    ModelFile(path: "localvqe-v1.3-4.8M-256ms.mlmodelc/coremldata.bin", size: 3531, sha256: "9ac719cbfbc018ce1f1168062ee1629b77bd86f4881567bca8668591817f402f"),
                    ModelFile(path: "localvqe-v1.3-4.8M-256ms.mlmodelc/model.mil", size: 349829, sha256: "11da4803a13bcc357550904fcbfeb4a169b0c4b38e529787aeed8a9b233c528c"),
                    ModelFile(path: "localvqe-v1.3-4.8M-256ms.mlmodelc/weights/weight.bin", size: 19281728, sha256: "fc5f290cbfb497718d9d9568ee965c352bfe4663bab49b30a10e91f8fcfff826"),
                ],
                markers: [
                ]
            )
        case .parakeetJa:
            ModelPin(
                repo: "FluidInference/parakeet-0.6b-ja-coreml",
                revision: "2952296ff1da4a6d6a7aec545e226367db80c612",
                publishedAt: "2026-04-29T04:33:26.000Z",
                localDirectory: "fluidaudio/parakeet-ja",
                files: [
                    ModelFile(path: "Decoderv2.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "86795f3f612cf5bceb5d3ccb62353e7b249ec0d947de2d92f3a493b41c61cfc3"),
                    ModelFile(path: "Decoderv2.mlmodelc/coremldata.bin", size: 493, sha256: "aba05a4a882fb8149c0229b0eb36e24269fb9f008e65f302eef37b1f6c982ed3"),
                    ModelFile(path: "Decoderv2.mlmodelc/metadata.json", size: 3316, sha256: "345b75575b055563b6adc5a6adb39d3bdd8b5bf06b171fcc8a07229113dfc8c5"),
                    ModelFile(path: "Decoderv2.mlmodelc/model.mil", size: 13106, sha256: "dd9367a6dac8128d6cbb22a2bf8c7da48fa15494f04b6a4ef7be091f55bedf73"),
                    ModelFile(path: "Decoderv2.mlmodelc/weights/weight.bin", size: 17051392, sha256: "a56d792edf3b88e30466c0b992bb7e316fa743c90f8809c2be9d2ecb8ffbd48e"),
                    ModelFile(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "64d086974fa873a29bac8face69e71df44f678e8591dc848650fdfbd4110730d"),
                    ModelFile(path: "Encoder.mlmodelc/coremldata.bin", size: 507, sha256: "6e24d36005b89f97ab672596f94215883b19008f556ac1874500385994bd885f"),
                    ModelFile(path: "Encoder.mlmodelc/metadata.json", size: 2930, sha256: "d06e8b6e3e305b9d15fad119e9b31d05229c00b532655d120c317e990d633511"),
                    ModelFile(path: "Encoder.mlmodelc/model.mil", size: 1086104, sha256: "151eca4da087e17fa187834f2e15ae84e91a866299f2eecd5f184ff3ee738a3a"),
                    ModelFile(path: "Encoder.mlmodelc/weights/weight.bin", size: 593943616, sha256: "257685d3fdb578c5d6d7f0a5460c778f6104bcf2f264e4ae704b885c69ad6dda"),
                    ModelFile(path: "Jointerv2.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "7dcee73505a75e1264f5d2c40f3767fe528768c00ed73b3937b354d10b41e779"),
                    ModelFile(path: "Jointerv2.mlmodelc/coremldata.bin", size: 521, sha256: "98c853843c56998e061a2749365c0b1e0bfd5b03f2f54465e843f3de83e8c148"),
                    ModelFile(path: "Jointerv2.mlmodelc/metadata.json", size: 3464, sha256: "192a4656ca8744e9e27317a9008ebde4b664dbaf46011aec85ae27b9715b9697"),
                    ModelFile(path: "Jointerv2.mlmodelc/model.mil", size: 11774, sha256: "0e4fb7f1307d2e8fc15542118856cd34ed589134cbb84f0bcd60387aba6ef17d"),
                    ModelFile(path: "Jointerv2.mlmodelc/weights/weight.bin", size: 6078924, sha256: "d6f24519c7c6959e8ec6fb078e8c05d912d292fcb57720c63fdc9291b1db122d"),
                    ModelFile(path: "Preprocessor.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "315309121ac09c8fb7ed9f8dab20a30e440530b527401af5abcf6d0cf959e495"),
                    ModelFile(path: "Preprocessor.mlmodelc/coremldata.bin", size: 512, sha256: "de3624dd8335b3b0391be95da73b59577916f3ac7d1c6d30a66fd16369af7cb8"),
                    ModelFile(path: "Preprocessor.mlmodelc/metadata.json", size: 2837, sha256: "6c12ff477a63450f41ca2b52451d767a9bfc91d70311788c04265786bab43d3e"),
                    ModelFile(path: "Preprocessor.mlmodelc/model.mil", size: 27152, sha256: "cd35cb142ca4db597e99b0cb8d3d68f087e7a9d3e330ce46c8c20d55ab0b1c59"),
                    ModelFile(path: "Preprocessor.mlmodelc/weights/weight.bin", size: 807968, sha256: "6512ba5d1acc3ffe6f322089c0ece5466f93c7ac77c267dd851a1fb517c637f9"),
                    ModelFile(path: "config.json", size: 2, sha256: "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"),
                    ModelFile(path: "metadata.json", size: 1269, sha256: "1a2bfaffb7b2fe463932b3a4ab3f1bc6011ffb7c3ee373b1c882490376090dd8"),
                    ModelFile(path: "vocab.json", size: 29658, sha256: "9db0aa7ab1f5d2714c20a7880cb452d753da91cb10de88cb289cda4fd473d50a"),
                ],
                markers: [
                ]
            )
        case .whisperTurbo:
            ModelPin(
                repo: "argmaxinc/whisperkit-coreml",
                revision: "0f63a7800b00dd0226abd051b906c246e1907482",
                publishedAt: "2026-08-19T16:57:48.000Z",
                localDirectory: "whisperkit/models/argmaxinc/whisperkit-coreml",
                files: [
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "b58d36a7f4a729570b46b424ed8d847baefa07580e6cb9d47773ae738f8b845a"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/coremldata.bin", size: 348, sha256: "ffa9eb76e8e9d9be75a4d527e5249e61d67fd43081c5aa110fd24efa6c8c5ea3"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/metadata.json", size: 1824, sha256: "3f8920fecd553c40dfc978e1b2664cefbac80d97937c2c160e079b37cfa95e13"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/model.mil", size: 7175750, sha256: "9aac7799f12bc5fc414cb0bd6b60536d4fb7723d8bb0d879e3c0ceb220b224aa"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/model.mlmodel", size: 441653, sha256: "c5eb570c19871d7b0c59e0a84718cc9c8cde77a94273886de87e866961262e2c"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/AudioEncoder.mlmodelc/weights/weight.bin", size: 1273974400, sha256: "98daf651a919978e28fe185daf55ce2f70085a8e59fa07fe8a4d08c87d368ae4"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/MelSpectrogram.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c5be419f8622083ac7046306400643539f0e7577c843448c36defc090d41e7ce"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/MelSpectrogram.mlmodelc/coremldata.bin", size: 329, sha256: "98efa1e351b759e078c4044668926d32bee886caf7596ae897e08e21da45565a"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/MelSpectrogram.mlmodelc/metadata.json", size: 1850, sha256: "2bc552e09a6f124d9e6c178dd1a6979e010206acb26308b2224887c9dcbeb35f"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/MelSpectrogram.mlmodelc/model.mil", size: 10143, sha256: "c270b95b5f81d7f7d0b8a3e8f991d4e5812a37cad29349868a35b91f3a6a4463"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/MelSpectrogram.mlmodelc/weights/weight.bin", size: 373376, sha256: "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "47703aed03fbfa5128e118cfe6519024006f953a53e921d66003f1412c27996c"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/coremldata.bin", size: 633, sha256: "605dad4099a82cf2c7afe93e6d8e322f1c16d4160ab27bd017ec2517b81c1bdd"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/metadata.json", size: 4756, sha256: "de6afb1e8fa1d01568b8d96283ca17af19f6124f151d0fdbdbd5917edc7b4836"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/model.mil", size: 132680, sha256: "1a1c2ec962fc7c9d2de9e2e4cf2d3827c8671f86a918b5698c00bf62c322ed3f"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/model.mlmodel", size: 113164, sha256: "03b79e4355e814c56239ea809e5d8f6432d70d74256bc9d70c27184fe9fcec48"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoder.mlmodelc/weights/weight.bin", size: 343933748, sha256: "47b2703aa37448e09cf2f06e45984fabd5ded4c34ba3400cec38a5294af39dc1"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoderContextPrefill.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "97639d36c7b137ea51c3c39b175911788f4d4a601ab03cd67a4b14164c3145e1"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoderContextPrefill.mlmodelc/coremldata.bin", size: 380, sha256: "2c159f5c862ec187092ea58e755d8c0b298952e22f3d75da023d7693c1c7389e"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoderContextPrefill.mlmodelc/metadata.json", size: 2240, sha256: "eb88dc350fa6748a8bc3fa5fb10958152c138752ebbbac1824d2f99b4c9fc068"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoderContextPrefill.mlmodelc/model.mil", size: 4092, sha256: "990ff5052fd817e28ba7c34d9d06d324c69c7c0630b6eaac9cfdf08329dbcb34"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/TextDecoderContextPrefill.mlmodelc/weights/weight.bin", size: 12288192, sha256: "1310070082639173e9d81508c5f220692d489e85655aa6883cc1c7506da7fcfd"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/config.json", size: 1149, sha256: "f01d83dd891791d6f12421c05d3ed8ebbe70866f10d6c9a7a7e80b558ce5a0f1"),
                    ModelFile(path: "openai_whisper-large-v3-v20240930_turbo/generation_config.json", size: 2767, sha256: "7fbb053a023be11fbeccd8421811610308143daa93d9617c52aab4a0fa1491c6"),
                ],
                markers: [
                ]
            )
        case .whisperTokenizer:
            ModelPin(
                repo: "openai/whisper-large-v3",
                revision: "06f233fe06e710322aca913c1bc4249a0d71fce1",
                publishedAt: "2024-08-12T10:20:10.000Z",
                localDirectory: "whisperkit/models/openai/whisper-large-v3",
                files: [
                    ModelFile(path: "tokenizer.json", size: 2480617, sha256: "6d8cbd7cd0d8d5815e478dac67b85a26bbe77c1f5e0c6d76d1ce2abc0e5f21ca"),
                    ModelFile(path: "tokenizer_config.json", size: 282843, sha256: "844b642c73a91359722f47b35705f7174686df33d252695d8572cf9ac03a6389"),
                ],
                markers: [
                ]
            )
        }
    }
}
