#Requires AutoHotkey v2.0

; 由 Scripts/SyncPetActions.py --update 生成。
RmtPetActionPacks() {
    titles := GetLangArr(["活力运动", "日常问候", "桌边生活", "竞技赛场", "乐器演奏", "魔法练习", "四季物语", "甜点时光", "动物伙伴", "冒险剧场", "主角登场", "兵器对决", "极限挑战", "迷宫寻宝", "星际远征", "奇幻职业", "游乐街机", "童话舞台", "海岛奇遇", "机关工坊"])
    packs := []
    packs.Push({folder:"Actions01", title:titles[1], bytes:30813959, files:Map(
        "RMT_StarJump.webp", "296b9298f7fb6c441f2746b16b552f1e3b4003e4311ad0d3612f9965f5896473",
        "RMT_OneTwo.webp", "3d0d4ff9696fb410a304befa4a1cc4bd220198f0870fd78ac8f2f8ef114aa440",
        "RMT_Dribble.webp", "b43ed51d4ec35cd50a8abc198ddd268f7c0fbff44ba2c4f028b7409f7920a6d8",
        "RMT_BicepsCurl.webp", "8810b095f2858dfba5afaaa188b134a62571daac6d628851fccca9fbc0a3bb43",
        "RMT_SnapKick.webp", "e2afef95c9042db20b2d6c25d27faf1475fafbc0d242e14a28e36bd1579a3c4c",
        "RMT_Arabesque.webp", "9d2a4badf82ee2428fa19bd83ecfcd6340328220e4c5cdcacaf41053cb7e33dc",
        "RMT_PomCheer.webp", "4895cc05aa483b6d5f5769843cbf1ca714d8d6147342c654a48e162115989586",
        "RMT_HoopSpin.webp", "4a206c028c4808bacb1da25d598ccc55686d86680ac93facaad36fcee4f00132",
        "RMT_FoilLunge.webp", "3e2a9c8ec0a3aeb5279271839f4cd6ef2d18f4cfc12522284adf605f1866e6fc",
        "RMT_SideStretch.webp", "8e5a5abe9d35353b2aa5ca27e2f0d45b648e907b1f4172ae7529d4fcfe01765e",
        "actions.tsv", "df3c33f3b845cbbef246c6447474fb2904fae43f92860c95ebcd66bf6cf3becf"
    )})
    packs.Push({folder:"Actions02", title:titles[2], bytes:34932194, files:Map(
        "RMT_Curtsy.webp", "ecd6bc9083b7ed66d608a6da0d273d20a444cbed1bad21aead1180824d13e325",
        "RMT_PawWave.webp", "cb77435253add570fee34172f05272d4cfc0bcf7ee442a75a04d033903ad537d",
        "RMT_LoveLetter.webp", "15bf0e6987348fa0e337a8d3f1b65695ba106be2b31c871644f9d5d906617a7d",
        "RMT_HappyClap.webp", "259dd319795dcb89ad6fceaa92e0fad0bf69457a9b3f034b967599c19a6d9da4",
        "RMT_Peekaboo.webp", "ca70910c8f5ba98fb3daefc4dac755785cc3e6f4bea56f065d5964277216118c",
        "RMT_Salute.webp", "32af057b3346100109ced68ab8c5792a2572bb6385e6291a476cf1410c4a6622",
        "RMT_BellCall.webp", "8bc6beadb7cfe06a053c2375b0ca586715d6c48d0891be823831f36e3c88809d",
        "RMT_NewYearBow.webp", "92f501815d1fa876a4ddb114a5414c3d5e9032b11c78f6b6ea717799f13d2eb4",
        "RMT_WatchTap.webp", "70ea211aff278643a61e0b119a18e238a615bd80718b5aa6c56e1ac10e84eb11",
        "RMT_Farewell.webp", "bc58043f92f2a387983a8fef7273519fb6eefc3d022ad5d705f332808c1a9803",
        "actions.tsv", "8659415ada4fdc971ed1ad6d3fcf9ab926b20c569a61bed6c0b510f59c19b25a"
    )})
    packs.Push({folder:"Actions03", title:titles[3], bytes:35301910, files:Map(
        "RMT_Laptop.webp", "82676b2153dc01fd958295d8d0e3d64221d0f27aa51723ec40b8575a277d0962",
        "RMT_Sketch.webp", "e1306fcb82795c220e8c992e01e50af90612b148c5bf0696322ff20b0d520dd8",
        "RMT_WipeGlass.webp", "9e80caf079eeab39ae89eec5400380b2eace0404d51586b70b916846102edb82",
        "RMT_Seedling.webp", "cf23f670aafbb4be87b01b409bbf5f25481124921b496f7aca6b7eedd6b76ec4",
        "RMT_PaperPlane.webp", "08fd3e05bf3ac43b43ee7b683984f3857303667ff8f0f9db78ee3cfe08407ac0",
        "RMT_Knitting.webp", "b820adf90d0cb2d6dce50ae1f5e3586c2ba071b7782384f444566ebc51dd1915",
        "RMT_Portrait.webp", "a4405f1f4a190695463ce7d747cfca00727fcb43e439e3e8b67c48b2fcc1f013",
        "RMT_BeatSway.webp", "0c023cab057c17dfba1dfac5201a2a21b1f6d9213b3b6fe0dd98ea20bd74bfde",
        "RMT_BookBalance.webp", "69783587f9a5c9f8937d0cacb712727acb54aa76e682794f912cd9fe1bd6d5c1",
        "RMT_Approve.webp", "77f0fcda2cfd3202e8895a1b35841a7a92db5a1528309a77bb26308ee6e59f05",
        "actions.tsv", "f9973877f93cf30f21c7aae59f8abc14b0f7f9517b0373ecdb76d55c5b6da167"
    )})
    packs.Push({folder:"Actions04", title:titles[4], bytes:18490621, files:Map(
        "RMT_VolleyPass.webp", "1c6617e19fe3c09dc06e9b18cd4764f3b69f24891bb21569941bd17bc83fb166",
        "RMT_LateralBound.webp", "2a9cb87b2d3ce3e5f921acb5e63de68f19847de906c41c91b1e2c33778bce892",
        "RMT_Forehand.webp", "f4dd05890eb1ad9719ff99ccd0050ba54adba56c30a08a4c95def125250a8574",
        "RMT_JumpShot.webp", "79232ee0a68b4a68a1d21746681b00f26c0c41401be5e54757e758d2f79d263f",
        "RMT_BobWeave.webp", "97e11af9d10adf16dcd5bb7048ce1e4a7bfc45b90ac77753b6b57d81d044e4d5",
        "RMT_ChipShot.webp", "2ee8c50a87e595bda5c5160b3e09b38eb7464c8ffb2b5f1afc17a473f0e4565f",
        "RMT_Handstand.webp", "bd10ab5e89546fef06b2de661931c1c8895954ac8a2cb0d66b4d0b4d31ab3538",
        "RMT_Hurdles.webp", "acebb541e456c5f6adedd64d377ecb71ab44c47891965757bddda938ae7ee8ae",
        "RMT_BellSwing.webp", "270ecef5d75eba81550d670cb208ad4e54d5b30b79acceede849daad6d0f50bb",
        "RMT_Fastball.webp", "0725a990fde44178022f63f36b6197930f24fced17729f910627ee6e67e2d631",
        "actions.tsv", "b856282d547d7bac08a191d8cd65d50dc66f863d182908d5252d1e1ffb69caba"
    )})
    packs.Push({folder:"Actions05", title:titles[5], bytes:35556669, files:Map(
        "RMT_MarchDrum.webp", "ab4ead5b8b35b3906b547a50cbdaabccede921dd263afb5d1a0091e042bb0503",
        "RMT_Harmonica.webp", "72198c233cb4b3462ab0639b6e90c49601a6bc2320db7f6059845f93e59346e0",
        "RMT_Maracas.webp", "a26b4cad64e3d68a73e180e65eca157b048ec0046c8e64e0b27396176ff957f0",
        "RMT_Violin.webp", "76021b5df9c34e5981564a2f979655636957a104f45fbdb9c20f2384dec1cbfb",
        "RMT_Accordion.webp", "e5cf84e0089b45ee71754755b0f9df0eb63203ba0d956e00d0c071638dea29dd",
        "RMT_Trumpet.webp", "123cf07f7d77c1c7ff92ef08fa1705bc3a35eab320988bb3120e723acd751346",
        "RMT_Cymbals.webp", "2e08f25a90ce810c32a7cf47c15b38acf1fbcb99dcddc0dee6fad87b261759cf",
        "RMT_Ukulele.webp", "e32331a2d79970ec3af84cbc8bddc68437b338458bdef45191111fd01b395280",
        "RMT_LittleHarp.webp", "7899a6b2b33f61365ddff872ec711e82fd44124025c1136d90a801f5b1b78c6a",
        "RMT_Conduct.webp", "9c24a6a84ef4681bd9c4ddcb8f9c224d08a95bc8b371d780292322a688fb8123",
        "actions.tsv", "a64c21c6b9db81435bfc49c5c95bd513398578440b83cf80a4e69852bbd1bc9c"
    )})
    packs.Push({folder:"Actions06", title:titles[6], bytes:32233234, files:Map(
        "RMT_FrostWard.webp", "fd6dc855aec0c9e813c716a919eb29a67272a92f59de4ebc0c15bc22d8fdb485",
        "RMT_ThunderSlam.webp", "4bdb41afd088a002191c30bc3fe2dbefa668dcf74e9e6d19d2a46a60e5f94ca9",
        "RMT_GaleKick.webp", "3e29aaba4738cdbc68f3e947395ddfbc1075e79501c943864eeeeeb32277601e",
        "RMT_FlameUppercut.webp", "370d2b056af2311f9a003b480c5a970af9e50ce01b5c1864501e5c45ca410746",
        "RMT_MoonCauldron.webp", "620489922c1f3374572d08d222c161916fc4e207f0c9234e0c1836e4f2bad07b",
        "RMT_BroomRide.webp", "b26945be4a4f7f129f74e483737e4c74901897e91786e8b9a3bfbbd2602893d1",
        "RMT_HatRabbit.webp", "c4cf361c5d40364d2964b84c8c707dff6ddc37d98f55fecc80d8de6b21518c5b",
        "RMT_StarTrance.webp", "ad45888326e4dcece0c7e9180c59d5237ad39a39da76c5c93ccf76e7fc13df0e",
        "RMT_SneezeSpell.webp", "a613295331ce9665cf0d188239d1df69c368336192bdf0cf200dc21b2351ab05",
        "RMT_WishStar.webp", "b778bd81ad950999ab85d6c988d879933f5296142cbd41676990b18f0b86ac08",
        "actions.tsv", "5de9adab5b02f6f30cb301fc88e0b649314243de63f834d7c95e9b365776e8f0"
    )})
    packs.Push({folder:"Actions07", title:titles[7], bytes:35850836, files:Map(
        "RMT_SpeedSkate.webp", "a6c613af2589a047aa3970bfae81769bcbf0ef14dae0186f92ed4ead6c84f029",
        "RMT_IndyGrab.webp", "003be7427f56fec39cf8bea97ecc4be8c8c3de57cc702b2e95738dfa3ff40aee",
        "RMT_SpringDrizzle.webp", "14c07ba562b7cdf095de3b952a1ed1881dd4a2576b720dea129183106a164bb0",
        "RMT_Dandelion.webp", "1b021b373c6d248501960a278b692b942693704981a27ae912fb8703ecc4aada",
        "RMT_DaisyFan.webp", "be3056e7be27a16d6cfa10ba2fc45db808125b47d635ac975a61cb13a96af4d5",
        "RMT_DuckFloat.webp", "5b8848dd2810cc1514ed9ec80c542c4c0215833e71090ea7f279acabaa079d6d",
        "RMT_MapleHide.webp", "5c62715626edeeba335b10d16f1411b1f19a9fb377b7860b0eadeb4273dd1c5f",
        "RMT_PumpkinLift.webp", "87749f79307f99c6d4e9fd7babee2cf4554f545160e9a55729ae8d585965b52e",
        "RMT_SnowFriend.webp", "6993ab880f60553765c6ea8ecd027af00ac74b9b118ca9c1ce727ccfb6f7f4d1",
        "RMT_WarmMittens.webp", "404077e116ed6793ee672461e32e7371d0fdb44d9eeda53ee420d02a18a142c8",
        "actions.tsv", "38b0f7cde47ced3acc276247146f3bfe08a6b8f02e2e7c8cbf44b77c19ede0dc"
    )})
    packs.Push({folder:"Actions08", title:titles[8], bytes:38622743, files:Map(
        "RMT_RollingPin.webp", "3af19e6799fa5e595f6c3ec2594f437226c38df92951cdcbd3f0bbe90eeb6b6c",
        "RMT_PancakeFlip.webp", "575d46edc08bf6b454dfcc504eaeda1eeaba706d7b364e0ecc3282fd0434e825",
        "RMT_Frosting.webp", "362cfc82c6aa767d4d72daad5c852afcf7e1cf4aa8c911944e3f59e63947f0fa",
        "RMT_MochiPound.webp", "4d4efc399bb5435ff3f3fe5bf98a72407f352ced11b428e4feb83afa45245e38",
        "RMT_Taiyaki.webp", "def1d12f0b5c56e87cc9a00aff1c2d659f779594e7eee6419c79e4b82e23b8bf",
        "RMT_DonutScope.webp", "6a25143d0aee4b5dd134f540395aba8f673fe75f0f6adc43a6ac217735dc164c",
        "RMT_HotCocoa.webp", "3685c05006a473c71a2f030c84ba8037f4130d06fb2a7b7cfbe8b4f6b92b0069",
        "RMT_IceTower.webp", "0912796ec52a62bb5c51316be0b6ac6b98d5e5bab44c7b0b1e7b8f9ce98a0362",
        "RMT_TaffyPull.webp", "c5b2f8f3165997862fd81ae3a836a4d5280eb6c047334d2193f53048d0856d43",
        "RMT_CandleWish.webp", "bda38447af7060ba0be38a878c6e6829db679ef7bdeb31ffe86a6c096432a34d",
        "actions.tsv", "c0f25543b40c91c06937aaa93e4df68a3f1bc4a8d7a587a6b2482a2186071296"
    )})
    packs.Push({folder:"Actions09", title:titles[9], bytes:39790704, files:Map(
        "RMT_PuppyPaw.webp", "943509e39f26c54dd53479cc8415ab94f2c096b38834f66af18b5d5c644d06eb",
        "RMT_TabbyNap.webp", "abe0be9bec7279f25b1fd5d763f42fc13c39590f3963d77a8eab957e6c12ac3a",
        "RMT_ChickParade.webp", "f25a0fa2cb54cb59f4d66ad2eb1b771ffbe699301aa349f3ea3fa558fe46b48b",
        "RMT_ButterflyKiss.webp", "6b4eea7f931a138786aac8f5239e502c18194266a482d3c394035b2ce3822f35",
        "RMT_CapyRide.webp", "46561a030e47ff7c1be59e663402431b500c9a5794973c709a661cb605f18b95",
        "RMT_SquirrelHug.webp", "31b6a844d032186cb8e4cf1e25c0462ef0d1ab07a22caa2493777f06b9be15a6",
        "RMT_PenguinSlide.webp", "d5d9b5aea0b4dc99296049651a3fd32dd3af35bbe7d82a0df561a5d5b7b1cbfb",
        "RMT_GoldfishLeap.webp", "c762f014f96296164ec02285760b7c3c35129810eca7ed6978a058b0609eef19",
        "RMT_CarrotTug.webp", "5140312d6a35f4e540bf72e311b6725094bf6bc647cc1ea402c42cfe434ae48b",
        "RMT_OwlFlight.webp", "80bccfa40067ab699815b72aadd862052cf7f6f8049b86826a738ff5d1d1672e",
        "actions.tsv", "41cca2de215f7cb9eda8dc5054b76cc16aaea5a96f05a18e925edf4182fea34d"
    )})
    packs.Push({folder:"Actions10", title:titles[10], bytes:27845169, files:Map(
        "RMT_StaffThrust.webp", "6fa377ff715ce7111a6245215aa23c4b465d491c7b624fe2e5a50b0e7fe0148b",
        "RMT_BackTuck.webp", "b4c18601bbb7d4d05691fa6f2a4968961235878d7a269d5c5ab208ae2919c627",
        "RMT_StarShield.webp", "53739635277a8dbc789d8db2df21b081cb75af090355778595e705ecae2fc8ee",
        "RMT_TwinArc.webp", "82e45afd94fb1e2cc021f18e4592c5aa6d0356834fc0bccfa09f513330a5748e",
        "RMT_Boomerang.webp", "5d4305e6e3291b258b9d728ddf37ede87448d15f51f94c4186d57322d86db21e",
        "RMT_FallingSlash.webp", "51e88073bfcc77e7ef0ee5205c300074d5506e4e03427846108cc96296807151",
        "RMT_TreasureMap.webp", "9f500a75a3606757560e75fc6f773f184b8343da945ec52b5b27625ff28398b8",
        "RMT_ScoutHorizon.webp", "eef2b743c43adae25e0563cb2e4182fa0f732093ce22aa70c8b649f8ce69d0cf",
        "RMT_DigTreasure.webp", "f3dd76d8f2514ec10e175f0654d38d13edc0e4ffa4c2b168496b718ab5307571",
        "RMT_TreasureChest.webp", "6214ccad6d5abc8f51832581f9f5130ab3340fb5be266ebb2b4dfe719534a58a",
        "actions.tsv", "474d5ffb536ffe0394918d8ac8107c6b362eda28f198333321b483a8470e326b"
    )})
    packs.Push({folder:"Actions11", title:titles[11], bytes:24285716, files:Map(
        "RMT_Layup.webp", "a144db3acf7c247f42bbcfaccebef35226d38ee2f576967d6f61fe0e27a2bdc0",
        "RMT_BladeCounter.webp", "714fc86876a206f4a1a40ce3568e175ee87396760e5c000e78ddca7d3fc322f6",
        "RMT_SunBuckler.webp", "7641859e789ed64afc620e05bd36bd93e03c53da9b4e1d712bce50fcd8516556",
        "RMT_CoverReload.webp", "73d83c81e53a27e347108c1ecd994ccbb7907e651a3aa9f78b30fc06f6d5cb02",
        "RMT_ArcadeCombo.webp", "5ba246c85ab20f25dbf24ac02e4a0f18642bd4e2b985c814a22901dc33fd9ad6",
        "RMT_CloudHands.webp", "0a03829a96a42f692c530963b389343ada2abcd9c2bdd5e1f7cf6a5a4ec4e9ed",
        "RMT_ShadowStars.webp", "c5e2f010bf14d2e31ff0931cea5d0ae9a25cad0ac0f68b073875dc4cb378d9eb",
        "RMT_RiftDive.webp", "b5c40a29ad26c2bcc91395c321f0c96c48df87aebd549801cb399944d624f2b3",
        "RMT_SolarKnight.webp", "59f8e6d40a3d0ed20faead65d7ff88baa47d883d2924b01b60f40921f0fcd1f5",
        "RMT_BicycleGoal.webp", "192096abb6ca06f688c016dad7228174cabce3b87fd777ac6940a3acd1f0d3de",
        "actions.tsv", "fef6b1313cad23fd7dc4bfb60b14b52cd7b5b1f789265e48fc0d0cd93f626032"
    )})
    packs.Push({folder:"Actions12", title:titles[12], bytes:24560238, files:Map(
        "RMT_MagmaBreaker.webp", "32a3977bb7b78df64b679b49098c7f4f55551722ff0408eafbd7bae0374dde9e",
        "RMT_FanGale.webp", "f7b44d6efe1be7212036ef31df1e924a632c7a5882e23820a0294d6b3dd8f6ac",
        "RMT_SkyHook.webp", "f37c205a39a5ae7fb64248f3f5be44092f4ab3860de9c58715aebbd3850d834b",
        "RMT_ChordBreaker.webp", "a65b0b21286087586a12eafb5eb4cb135e5d473a15a14283630495f7f83eaeee",
        "RMT_PaperSeal.webp", "9f49639820a17537d4772cc112c42eac2bf6ff503705d95985cea079164e15c7",
        "RMT_VaultKick.webp", "935ab47a95a76bb0bbc2a752f11c25b1d232ad3f7c17cd2fb7e5ea13a43186c3",
        "RMT_PunchMeter.webp", "512279ed344b31746c8497444015a7e9474e2a74baeb19d19b1e832d7fd87da7",
        "RMT_SwordRain.webp", "dccb5c4a574c8628fa10fb95b6001e16b974a0a22f13dd16f981fb86dad7119c",
        "RMT_FrostLantern.webp", "9ebcf38f3a773631e95e996914414031f5bb30e59304be9454d4895bd17f50d4",
        "RMT_JetCannon.webp", "41c1f622699ee581c92069efee1db4325b664e3cae47045dbb7131b5e77e78a0",
        "actions.tsv", "02be26c46cb4b74f7dc32f5c1242219e8d9c9e52516024379bbb956971846b50"
    )})
    packs.Push({folder:"Actions13", title:titles[13], bytes:20890472, files:Map(
        "RMT_Kickflip.webp", "90dadac04186673b4505eb69f4ccabaa74e890ae2f29a92be148760126af4f2b",
        "RMT_DynoClimb.webp", "fa158651c267b88766a0f99b694146a7fa2d65d003a49dbc3d609024640da301",
        "RMT_BmxWheelie.webp", "30607c36573c0cd74d44cd8c119910333752bfb0f19ad00be4948154ff543b48",
        "RMT_RibbonLeap.webp", "ca710f22a3dcb94c8c3db0d17a1568df40e2fafe65dbfd2ca07cc194214e5b40",
        "RMT_DivingSave.webp", "5c7c2173e255f3d72649a3218b26bc425552376e29a49cc98fd9ad2919186700",
        "RMT_IceSpin.webp", "fe6e726cc323f9c8ece03e4a3467c025747a8c6bc0bbec92f117f08ad04ec9d6",
        "RMT_KongVault.webp", "c90b3d285b19312192ca33c1b944cb95ac029fb67630525560432bac1163bdb0",
        "RMT_CurlingTakeout.webp", "fadeba8c978ba2ada52d88e7597ffda9b4c71e4e88fede6a7b31b7c6f93db817",
        "RMT_HighJump.webp", "c86dca889798a42f2584788a6b58efb5e722bb49fcafa7f3a5d124831eaa4c0a",
        "RMT_WingRace.webp", "c1dcce66bae55f5f3c650ae250f0d97e07046a32ffe036dd9ddb46986161545d",
        "actions.tsv", "9ab1c914d5ee528b10b328dc077fa729d4eb793da68ac687245d2398d89c0ab9"
    )})
    packs.Push({folder:"Actions14", title:titles[14], bytes:36147674, files:Map(
        "RMT_GemBat.webp", "0bea2f64a973f3cb02de672fe2ce201f71bbbd91902219ffbb5fd2a3c2724f14",
        "RMT_StarKey.webp", "7b1dada39deeae1a8735a88aa505dc2ca3fec421cc2722a3fecfa073e4711e4b",
        "RMT_RuneBlock.webp", "eb8c88756ed50f76bc0541d8fe160e84b6969c169ca21a3bb9540f8e22c40836",
        "RMT_RockEscape.webp", "a5f87ce4eeddb7ee2be3454874119073dec9e1f39a286fdab4abeb987437a74e",
        "RMT_DizzyCompass.webp", "5a09d5fbb512a9c9e2d73268620150966243d397af74f4806233b884db0d1590",
        "RMT_CrystalPick.webp", "a094716a5dd200c060f88d676c469863528a0f14cfee77a106f923d72ee994e7",
        "RMT_JellyBounce.webp", "16f9b94bc854175d13a0bd64cbe91d2c9d7a172b3f6cfd864eb824573b40ab88",
        "RMT_FluteGuardian.webp", "6461fc39ce0cf907fc63eb19e4e970931b2245d09c1c4e41d46acddd8e70a8d9",
        "RMT_CartJump.webp", "2917f7a35f16b14e5cf98a8c278e6001b1d1dd182d3728b3f4e5179305d318f7",
        "RMT_DragonHatch.webp", "a4a58ffb491bbede418d4bcb90e6297dd7154cff574589680b5ab823e72a6f2a",
        "actions.tsv", "150c26f714e943a0cc0d8389e5f4751012b8a0f00841a4b0f2124d98f86097ad"
    )})
    packs.Push({folder:"Actions15", title:titles[15], bytes:39626063, files:Map(
        "RMT_MoonHop.webp", "4df2998fbbbaf66168897886d0174603df2053db1d3860f060dfd28da800b33c",
        "RMT_SaucerPilot.webp", "1f9edc63156c4404858fc02a4f5b7047a21f09d98a7569d7dfd5080ce820d7a0",
        "RMT_PlanetFlag.webp", "43ce5a63c3fc7b46fa6eadfa80d2cb4f697b5d8dfa679b5221798c011ea66ab4",
        "RMT_AlienFive.webp", "d8b6e47d1d23490ebdb277c9ba9cc0b17413e486beea5344412d7d586ae6c913",
        "RMT_MeteorGuard.webp", "61c802a0fbdb306c89d9deba8d646daad59fcae7b6e0fb52a39eda5f91551de5",
        "RMT_OrbitLunch.webp", "0dc4ae69cb42752c6e840ac1d4d12f90688df3f2e83faa6480eeeb7eb66d5ddd",
        "RMT_RoverRepair.webp", "dec41754c43126706e248a6778a9b0939f0a12009463f7f841e2d60d3f96f185",
        "RMT_RingSurfer.webp", "4325a6ad06f43f939e98e784417b4241c407f535ae7dd69f49e62dc558a8a242",
        "RMT_EarthReply.webp", "a5864c619dd51618c82d99d680c936bedbb654ed3eca4e8abfd2a7746c3bf48c",
        "RMT_Splashdown.webp", "233da96f448beb09c1087289aa1446c2994cd5c7156d753d646e56bf0c70c984",
        "actions.tsv", "631c572f6e5d26d423102d294adc91fbd4a60eacaffe60430e0e29d5a850b577"
    )})
    packs.Push({folder:"Actions16", title:titles[16], bytes:41783259, files:Map(
        "RMT_BloomFawn.webp", "ecaa56ce2b8f0dfd7204064aba513c31a8ef783baf6758bb800c0ead974ce930",
        "RMT_RewindVase.webp", "b8db1b00dc6225ab287fd066461f4a030f8b5c5e3691378e10cb196a7bdf1545",
        "RMT_InkSwallow.webp", "533217e3ff30fa39ce05f8fd748e760c8f7b853c4abf051a9bc5794f68a454c4",
        "RMT_CallGriffin.webp", "6bf04564599364ad4ef382d64552b755b8ad006263c712b61c6dee358649831e",
        "RMT_StarForge.webp", "ffff0b833019a423f7ecd4adf47feee9899d7d978d7d736ed7c85f72032a958a",
        "RMT_MoonHeist.webp", "c962452d182e34b11f2c799f43102947678c58bc5468fd2b13e735fbef565736",
        "RMT_SnowOops.webp", "f302f831b8204b16d5bafe8f3c4eef29e49f48757bf07efff35bb30a85952570",
        "RMT_LampWish.webp", "28368a323dcc3a46f2af029ae9b6a22626ee275f6daf8634dc6342107d8e9e5f",
        "RMT_DragonPost.webp", "e54d5de563bba20aa7e37f2cb9a99ae695ded0f7abf594fb725c51ff0c1b9c8e",
        "RMT_SleepOracle.webp", "5f0fd88064623b9b8f3aae9d8635a8b2cd2137028c69a89f40ad98db205f517a",
        "actions.tsv", "723ca892f1edd5d2d6baac5dfec4312d3d555ff6cb27d1d4b9ccc8d4c09edfc9"
    )})
    packs.Push({folder:"Actions17", title:titles[17], bytes:40621594, files:Map(
        "RMT_ClawVictory.webp", "50cfcd1fd096ae8c3e575024df1bf2f007391ebde0d4cb222ad92fc8c01ff995",
        "RMT_BumperCar.webp", "0d57eec264cff5537ea663583624dd4e5ea3fa8fc1d4969b72319269273ede8d",
        "RMT_MolePrank.webp", "6f2469d7c7cbe84566c2874b39fbca1db8ada54c0337d07cb449317432e43dcf",
        "RMT_BeatDrum.webp", "287f873924860ad41ca6338a046a7805e1069dfd7d724683da9620c5b1930726",
        "RMT_RodeoNap.webp", "30a69a34123a95f26689fd8bcd6ac0ac6146ff61f2150e8203800c472f9eac04",
        "RMT_GhostScare.webp", "65819075ff9913f5dded0504d792c64e247750b0fdedc22f481794fcd42869c1",
        "RMT_SpinCup.webp", "ecd8f3bf8551612cc40133dbbeb7b2fbf31939593b21db72eae78eb7869d7df7",
        "RMT_CometArcade.webp", "8f1406fffb9795a63c9df52d619ddc0fc7386c79e9b6e93f4835bf36017ebc9b",
        "RMT_FestivalToss.webp", "1e7e40ea2945e2e64514f073a556424cb9e9450e6278c72213f345c304ce6d26",
        "RMT_ChickCapsule.webp", "f2c2abe53281a89895ad44311791f5c2c68f8a1314da163356594568662c6a35",
        "actions.tsv", "ec2f4a2318f22f7c68850b94cfea2d44c81fea8b3cc3f1a95407054aaa0726d2"
    )})
    packs.Push({folder:"Actions18", title:titles[18], bytes:51102257, files:Map(
        "RMT_BerryWolf.webp", "485e38cee54d7f843f4a1996dc241077a35a43e77a7cdf6e085cf0548fe6e62f",
        "RMT_ClockGuard.webp", "e2b8e72e3d9d6fa5714d3620f529e2b97ce55edc542f0f8087e49ebbeb03599a",
        "RMT_PaperKeep.webp", "115905b038e230ab8eaf299308404029887d59e0a656b31db7bb5658ee375689",
        "RMT_FrogSpell.webp", "418de85e4808b8d751fee89f0d6f0a603400908c327e18c9e66adb1a51df36f5",
        "RMT_MoonSwing.webp", "03f270bb5130df2fe52cdfdcc3f168119ec6246555a3cd15f9acbbf9f0ad00ac",
        "RMT_PuppetRainbow.webp", "fbd3d6e7c4b172274afaf5f1f66824bacea4b3e595358269120f10b1f9a076aa",
        "RMT_CloudBean.webp", "548760056a22fe40770da7112c2dc1ba24b4274bb00d499d12e70b2554be2788",
        "RMT_CarpetRide.webp", "9b82a5a26ddd2f7686d882ba86fe6938103d64e1c106b5162fed2de54e514e57",
        "RMT_DragonSneeze.webp", "32afb9f6ba6e7d7510e215c691064eead514f8eebe7f185ec79e7622d803a65e",
        "RMT_RoseCurtain.webp", "1c2b5892a4e1cd01d5329d8879233616d7e4824cbb2f17c88c77cca98c20fc38",
        "actions.tsv", "0dfb14a370fb52d6c4bb93b19059e46556028a25ddd0756ff8b1dc60fcd55772"
    )})
    packs.Push({folder:"Actions19", title:titles[19], bytes:42128885, files:Map(
        "RMT_BottleLetter.webp", "a78a65946037034c5897790e3061295fb07717ed0085e0feb91b90e67a55f57c",
        "RMT_ShellSong.webp", "9861319c0e42d8967652a8217bb2e3b6f3302e567e65e0b88ed73cacd3b49391",
        "RMT_DolphinLeap.webp", "e605a428212fc5172e2e43c958ac9024726a4fe8d61bb03ae071bd425a990822",
        "RMT_BigCatch.webp", "9ecfd0ec932c6cb4928bbc75cd49025ae77f230f8be400a443c23b3aae360e46",
        "RMT_OctoHat.webp", "7c3807bb432210cc196fa0be7375bf8c6e7e004ca8cef7f158bc0e57ce6ac1e6",
        "RMT_CocoFizz.webp", "b25720e252be80a8862e01effe57996dc38d098ed53bb7875739f7ec69996009",
        "RMT_HarborLight.webp", "80e7706fe77df269335355fb8ef0b8262175813e92156ae12920869ee95b4b64",
        "RMT_JellyDrift.webp", "bb1582d1e7c583e3d88dd7d5b2ce9ff2fa8a248dcd329b8a524aedf58b440774",
        "RMT_SandKeep.webp", "fc9456d2d87e1f9f02efa27ee1940bfb9f0440fbb79a5d14d2f8bcfa9f5ef626",
        "RMT_PirateHelm.webp", "8583bc411625f0b53ddf0629c22987d58d93255c3ce2140588a7325f59e38ca3",
        "actions.tsv", "c61c8282e128a8b8de7b6c43ada95247f3f236f60efe76cce0694f7309f31cbf"
    )})
    packs.Push({folder:"Actions20", title:titles[20], bytes:39707963, files:Map(
        "RMT_TinFriend.webp", "1018586fcdb5c4bbceac3a0cda4b288b14a7ec07e2500f0992a35fcafd3004bc",
        "RMT_MagnetTest.webp", "0f66137631291a77d440ef500dd504980c4d758269d55f08242a1271cfac7457",
        "RMT_RotorHat.webp", "9b2af848d00071983fdd1138c82ebd4fa07e1f1ce42463f29d15cf8498e96d19",
        "RMT_PowerLever.webp", "0c646e5da9a62155c6e4aa3dd9dd5433a1a882cfc4bcc1d0f67ae9725758a5cf",
        "RMT_SteamTrial.webp", "e584ef10936177249ccf189250810e866dd4efc26aa34c9f0da33adbba471da3",
        "RMT_SpringBoot.webp", "d672373884879c9c7a33dd55d0ba81006eaba2850e78e7586516f984531d0c1a",
        "RMT_BrassBird.webp", "5f8c3d9ed8313d4793b3a72bd5f020b044ed7af6a0093603ec102f8560ff0379",
        "RMT_AirBlast.webp", "83f693b249dab865db25fae46ac648cb1a62d10763255c99bfb7a0d0b3501453",
        "RMT_PocketCircuit.webp", "88ce7c417f398d0a6425bad60996f5616323e03b37d0af9a6d6b07791410726e",
        "RMT_StarRescue.webp", "0c8cb8a29c25a14239d0647349d36c26a16d586cd54c920eef7407a35f2e23b1",
        "actions.tsv", "b3f5fe08f204148c3f0facec38fae847a83876fa56852c11c39ba8079a9f1d0f"
    )})
    return packs
}
