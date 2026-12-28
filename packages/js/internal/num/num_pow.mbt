///|
/// `Math.pow` with the last bit V8 gives, which is the C library's: the
/// algorithm of ARM's optimized-routines (MIT licence), as glibc 2.28 and later
/// use it with fused multiply-add. Node and Chrome agree with it on every value
/// tried. Where a sum is fused matters: don't simplify.
///
/// For each 128th of an octave: 1/c, then log(c) as a rounded value and its
/// tail, as bits.
let pow_log : ReadOnlyArray[UInt64] = [
  0x3ff6a00000000000UL, 0xbfd62c82f2b9c800UL, 0x3cfab42428375680UL, 0x3ff6800000000000UL,
  0xbfd5d1bdbf580800UL, 0xbd1ca508d8e0f720UL, 0x3ff6600000000000UL, 0xbfd5767717455800UL,
  0xbd2362a4d5b6506dUL, 0x3ff6400000000000UL, 0xbfd51aad872df800UL, 0xbce684e49eb067d5UL,
  0x3ff6200000000000UL, 0xbfd4be5f95777800UL, 0xbd041b6993293ee0UL, 0x3ff6000000000000UL,
  0xbfd4618bc21c6000UL, 0x3d13d82f484c84ccUL, 0x3ff5e00000000000UL, 0xbfd404308686a800UL,
  0x3cdc42f3ed820b3aUL, 0x3ff5c00000000000UL, 0xbfd3a64c55694800UL, 0x3d20b1c686519460UL,
  0x3ff5a00000000000UL, 0xbfd347dd9a988000UL, 0x3d25594dd4c58092UL, 0x3ff5800000000000UL,
  0xbfd2e8e2bae12000UL, 0x3d267b1e99b72bd8UL, 0x3ff5600000000000UL, 0xbfd2895a13de8800UL,
  0x3d15ca14b6cfb03fUL, 0x3ff5600000000000UL, 0xbfd2895a13de8800UL, 0x3d15ca14b6cfb03fUL,
  0x3ff5400000000000UL, 0xbfd22941fbcf7800UL, 0xbd165a242853da76UL, 0x3ff5200000000000UL,
  0xbfd1c898c1699800UL, 0xbd1fafbc68e75404UL, 0x3ff5000000000000UL, 0xbfd1675cababa800UL,
  0x3d1f1fc63382a8f0UL, 0x3ff4e00000000000UL, 0xbfd1058bf9ae4800UL, 0xbd26a8c4fd055a66UL,
  0x3ff4c00000000000UL, 0xbfd0a324e2739000UL, 0xbd0c6bee7ef4030eUL, 0x3ff4a00000000000UL,
  0xbfd0402594b4d000UL, 0xbcf036b89ef42d7fUL, 0x3ff4a00000000000UL, 0xbfd0402594b4d000UL,
  0xbcf036b89ef42d7fUL, 0x3ff4800000000000UL, 0xbfcfb9186d5e4000UL, 0x3d0d572aab993c87UL,
  0x3ff4600000000000UL, 0xbfcef0adcbdc6000UL, 0x3d2b26b79c86af24UL, 0x3ff4400000000000UL,
  0xbfce27076e2af000UL, 0xbd172f4f543fff10UL, 0x3ff4200000000000UL, 0xbfcd5c216b4fc000UL,
  0x3d21ba91bbca681bUL, 0x3ff4000000000000UL, 0xbfcc8ff7c79aa000UL, 0x3d27794f689f8434UL,
  0x3ff4000000000000UL, 0xbfcc8ff7c79aa000UL, 0x3d27794f689f8434UL, 0x3ff3e00000000000UL,
  0xbfcbc286742d9000UL, 0x3d194eb0318bb78fUL, 0x3ff3c00000000000UL, 0xbfcaf3c94e80c000UL,
  0x3cba4e633fcd9066UL, 0x3ff3a00000000000UL, 0xbfca23bc1fe2b000UL, 0xbd258c64dc46c1eaUL,
  0x3ff3a00000000000UL, 0xbfca23bc1fe2b000UL, 0xbd258c64dc46c1eaUL, 0x3ff3800000000000UL,
  0xbfc9525a9cf45000UL, 0xbd2ad1d904c1d4e3UL, 0x3ff3600000000000UL, 0xbfc87fa06520d000UL,
  0x3d2bbdbf7fdbfa09UL, 0x3ff3400000000000UL, 0xbfc7ab890210e000UL, 0x3d2bdb9072534a58UL,
  0x3ff3400000000000UL, 0xbfc7ab890210e000UL, 0x3d2bdb9072534a58UL, 0x3ff3200000000000UL,
  0xbfc6d60fe719d000UL, 0xbd10e46aa3b2e266UL, 0x3ff3000000000000UL, 0xbfc5ff3070a79000UL,
  0xbd1e9e439f105039UL, 0x3ff3000000000000UL, 0xbfc5ff3070a79000UL, 0xbd1e9e439f105039UL,
  0x3ff2e00000000000UL, 0xbfc526e5e3a1b000UL, 0xbd20de8b90075b8fUL, 0x3ff2c00000000000UL,
  0xbfc44d2b6ccb8000UL, 0x3d170cc16135783cUL, 0x3ff2c00000000000UL, 0xbfc44d2b6ccb8000UL,
  0x3d170cc16135783cUL, 0x3ff2a00000000000UL, 0xbfc371fc201e9000UL, 0x3cf178864d27543aUL,
  0x3ff2800000000000UL, 0xbfc29552f81ff000UL, 0xbd248d301771c408UL, 0x3ff2600000000000UL,
  0xbfc1b72ad52f6000UL, 0xbd2e80a41811a396UL, 0x3ff2600000000000UL, 0xbfc1b72ad52f6000UL,
  0xbd2e80a41811a396UL, 0x3ff2400000000000UL, 0xbfc0d77e7cd09000UL, 0x3d0a699688e85bf4UL,
  0x3ff2400000000000UL, 0xbfc0d77e7cd09000UL, 0x3d0a699688e85bf4UL, 0x3ff2200000000000UL,
  0xbfbfec9131dbe000UL, 0xbd2575545ca333f2UL, 0x3ff2000000000000UL, 0xbfbe27076e2b0000UL,
  0x3d2a342c2af0003cUL, 0x3ff2000000000000UL, 0xbfbe27076e2b0000UL, 0x3d2a342c2af0003cUL,
  0x3ff1e00000000000UL, 0xbfbc5e548f5bc000UL, 0xbd1d0c57585fbe06UL, 0x3ff1c00000000000UL,
  0xbfba926d3a4ae000UL, 0x3d253935e85baac8UL, 0x3ff1c00000000000UL, 0xbfba926d3a4ae000UL,
  0x3d253935e85baac8UL, 0x3ff1a00000000000UL, 0xbfb8c345d631a000UL, 0x3d137c294d2f5668UL,
  0x3ff1a00000000000UL, 0xbfb8c345d631a000UL, 0x3d137c294d2f5668UL, 0x3ff1800000000000UL,
  0xbfb6f0d28ae56000UL, 0xbd269737c93373daUL, 0x3ff1600000000000UL, 0xbfb51b073f062000UL,
  0x3d1f025b61c65e57UL, 0x3ff1600000000000UL, 0xbfb51b073f062000UL, 0x3d1f025b61c65e57UL,
  0x3ff1400000000000UL, 0xbfb341d7961be000UL, 0x3d2c5edaccf913dfUL, 0x3ff1400000000000UL,
  0xbfb341d7961be000UL, 0x3d2c5edaccf913dfUL, 0x3ff1200000000000UL, 0xbfb16536eea38000UL,
  0x3d147c5e768fa309UL, 0x3ff1000000000000UL, 0xbfaf0a30c0118000UL, 0x3d2d599e83368e91UL,
  0x3ff1000000000000UL, 0xbfaf0a30c0118000UL, 0x3d2d599e83368e91UL, 0x3ff0e00000000000UL,
  0xbfab42dd71198000UL, 0x3d1c827ae5d6704cUL, 0x3ff0e00000000000UL, 0xbfab42dd71198000UL,
  0x3d1c827ae5d6704cUL, 0x3ff0c00000000000UL, 0xbfa77458f632c000UL, 0xbd2cfc4634f2a1eeUL,
  0x3ff0c00000000000UL, 0xbfa77458f632c000UL, 0xbd2cfc4634f2a1eeUL, 0x3ff0a00000000000UL,
  0xbfa39e87b9fec000UL, 0x3cf502b7f526feaaUL, 0x3ff0a00000000000UL, 0xbfa39e87b9fec000UL,
  0x3cf502b7f526feaaUL, 0x3ff0800000000000UL, 0xbf9f829b0e780000UL, 0xbd2980267c7e09e4UL,
  0x3ff0800000000000UL, 0xbf9f829b0e780000UL, 0xbd2980267c7e09e4UL, 0x3ff0600000000000UL,
  0xbf97b91b07d58000UL, 0xbd288d5493faa639UL, 0x3ff0400000000000UL, 0xbf8fc0a8b0fc0000UL,
  0xbcdf1e7cf6d3a69cUL, 0x3ff0400000000000UL, 0xbf8fc0a8b0fc0000UL, 0xbcdf1e7cf6d3a69cUL,
  0x3ff0200000000000UL, 0xbf7fe02a6b100000UL, 0xbd19e23f0dda40e4UL, 0x3ff0200000000000UL,
  0xbf7fe02a6b100000UL, 0xbd19e23f0dda40e4UL, 0x3ff0000000000000UL, 0x0000000000000000UL,
  0x0000000000000000UL, 0x3ff0000000000000UL, 0x0000000000000000UL, 0x0000000000000000UL,
  0x3fefc00000000000UL, 0x3f80101575890000UL, 0xbd10c76b999d2be8UL, 0x3fef800000000000UL,
  0x3f90205658938000UL, 0xbd23dc5b06e2f7d2UL, 0x3fef400000000000UL, 0x3f98492528c90000UL,
  0xbd2aa0ba325a0c34UL, 0x3fef000000000000UL, 0x3fa0415d89e74000UL, 0x3d0111c05cf1d753UL,
  0x3feec00000000000UL, 0x3fa466aed42e0000UL, 0xbd2c167375bdfd28UL, 0x3fee800000000000UL,
  0x3fa894aa149fc000UL, 0xbd197995d05a267dUL, 0x3fee400000000000UL, 0x3faccb73cdddc000UL,
  0xbd1a68f247d82807UL, 0x3fee200000000000UL, 0x3faeea31c006c000UL, 0xbd0e113e4fc93b7bUL,
  0x3fede00000000000UL, 0x3fb1973bd1466000UL, 0xbd25325d560d9e9bUL, 0x3feda00000000000UL,
  0x3fb3bdf5a7d1e000UL, 0x3d2cc85ea5db4ed7UL, 0x3fed600000000000UL, 0x3fb5e95a4d97a000UL,
  0xbd2c69063c5d1d1eUL, 0x3fed400000000000UL, 0x3fb700d30aeac000UL, 0x3cec1e8da99ded32UL,
  0x3fed000000000000UL, 0x3fb9335e5d594000UL, 0x3d23115c3abd47daUL, 0x3fecc00000000000UL,
  0x3fbb6ac88dad6000UL, 0xbd1390802bf768e5UL, 0x3feca00000000000UL, 0x3fbc885801bc4000UL,
  0x3d2646d1c65aacd3UL, 0x3fec600000000000UL, 0x3fbec739830a2000UL, 0xbd2dc068afe645e0UL,
  0x3fec400000000000UL, 0x3fbfe89139dbe000UL, 0xbd2534d64fa10afdUL, 0x3fec000000000000UL,
  0x3fc1178e8227e000UL, 0x3d21ef78ce2d07f2UL, 0x3febe00000000000UL, 0x3fc1aa2b7e23f000UL,
  0x3d2ca78e44389934UL, 0x3feba00000000000UL, 0x3fc2d1610c868000UL, 0x3d039d6ccb81b4a1UL,
  0x3feb800000000000UL, 0x3fc365fcb0159000UL, 0x3cc62fa8234b7289UL, 0x3feb400000000000UL,
  0x3fc4913d8333b000UL, 0x3d25837954fdb678UL, 0x3feb200000000000UL, 0x3fc527e5e4a1b000UL,
  0x3d2633e8e5697dc7UL, 0x3feae00000000000UL, 0x3fc6574ebe8c1000UL, 0x3d19cf8b2c3c2e78UL,
  0x3feac00000000000UL, 0x3fc6f0128b757000UL, 0xbd25118de59c21e1UL, 0x3feaa00000000000UL,
  0x3fc7898d85445000UL, 0xbd1c661070914305UL, 0x3fea600000000000UL, 0x3fc8beafeb390000UL,
  0xbd073d54aae92cd1UL, 0x3fea400000000000UL, 0x3fc95a5adcf70000UL, 0x3d07f22858a0ff6fUL,
  0x3fea000000000000UL, 0x3fca93ed3c8ae000UL, 0xbd28724350562169UL, 0x3fe9e00000000000UL,
  0x3fcb31d8575bd000UL, 0xbd0c358d4eace1aaUL, 0x3fe9c00000000000UL, 0x3fcbd087383be000UL,
  0xbd2d4bc4595412b6UL, 0x3fe9a00000000000UL, 0x3fcc6ffbc6f01000UL, 0xbcf1ec72c5962bd2UL,
  0x3fe9600000000000UL, 0x3fcdb13db0d49000UL, 0xbd2aff2af715b035UL, 0x3fe9400000000000UL,
  0x3fce530effe71000UL, 0x3cc212276041f430UL, 0x3fe9200000000000UL, 0x3fcef5ade4dd0000UL,
  0xbcca211565bb8e11UL, 0x3fe9000000000000UL, 0x3fcf991c6cb3b000UL, 0x3d1bcbecca0cdf30UL,
  0x3fe8c00000000000UL, 0x3fd07138604d5800UL, 0x3cf89cdb16ed4e91UL, 0x3fe8a00000000000UL,
  0x3fd0c42d67616000UL, 0x3d27188b163ceae9UL, 0x3fe8800000000000UL, 0x3fd1178e8227e800UL,
  0xbd2c210e63a5f01cUL, 0x3fe8600000000000UL, 0x3fd16b5ccbacf800UL, 0x3d2b9acdf7a51681UL,
  0x3fe8400000000000UL, 0x3fd1bf99635a6800UL, 0x3d2ca6ed5147bdb7UL, 0x3fe8200000000000UL,
  0x3fd214456d0eb800UL, 0x3d0a87deba46baeaUL, 0x3fe7e00000000000UL, 0x3fd2bef07cdc9000UL,
  0x3d2a9cfa4a5004f4UL, 0x3fe7c00000000000UL, 0x3fd314f1e1d36000UL, 0xbd28e27ad3213cb8UL,
  0x3fe7a00000000000UL, 0x3fd36b6776be1000UL, 0x3d116ecdb0f177c8UL, 0x3fe7800000000000UL,
  0x3fd3c25277333000UL, 0x3d183b54b606bd5cUL, 0x3fe7600000000000UL, 0x3fd419b423d5e800UL,
  0x3d08e436ec90e09dUL, 0x3fe7400000000000UL, 0x3fd4718dc271c800UL, 0xbd2f27ce0967d675UL,
  0x3fe7200000000000UL, 0x3fd4c9e09e173000UL, 0xbd2e20891b0ad8a4UL, 0x3fe7000000000000UL,
  0x3fd522ae0738a000UL, 0x3d2ebe708164c759UL, 0x3fe6e00000000000UL, 0x3fd57bf753c8d000UL,
  0x3d1fadedee5d40efUL, 0x3fe6c00000000000UL, 0x3fd5d5bddf596000UL, 0xbd0a0b2a08a465dcUL,
]

///|
/// For each 128th: the tail of 2^(i/128), then its bits less i << 45.
let pow_exp : ReadOnlyArray[UInt64] = [
  0x0000000000000000UL, 0x3ff0000000000000UL, 0x3c9b3b4f1a88bf6eUL, 0x3feff63da9fb3335UL,
  0xbc7160139cd8dc5dUL, 0x3fefec9a3e778061UL, 0xbc905e7a108766d1UL, 0x3fefe315e86e7f85UL,
  0x3c8cd2523567f613UL, 0x3fefd9b0d3158574UL, 0xbc8bce8023f98efaUL, 0x3fefd06b29ddf6deUL,
  0x3c60f74e61e6c861UL, 0x3fefc74518759bc8UL, 0x3c90a3e45b33d399UL, 0x3fefbe3ecac6f383UL,
  0x3c979aa65d837b6dUL, 0x3fefb5586cf9890fUL, 0x3c8eb51a92fdeffcUL, 0x3fefac922b7247f7UL,
  0x3c3ebe3d702f9cd1UL, 0x3fefa3ec32d3d1a2UL, 0xbc6a033489906e0bUL, 0x3fef9b66affed31bUL,
  0xbc9556522a2fbd0eUL, 0x3fef9301d0125b51UL, 0xbc5080ef8c4eea55UL, 0x3fef8abdc06c31ccUL,
  0xbc91c923b9d5f416UL, 0x3fef829aaea92de0UL, 0x3c80d3e3e95c55afUL, 0x3fef7a98c8a58e51UL,
  0xbc801b15eaa59348UL, 0x3fef72b83c7d517bUL, 0xbc8f1ff055de323dUL, 0x3fef6af9388c8deaUL,
  0x3c8b898c3f1353bfUL, 0x3fef635beb6fcb75UL, 0xbc96d99c7611eb26UL, 0x3fef5be084045cd4UL,
  0x3c9aecf73e3a2f60UL, 0x3fef54873168b9aaUL, 0xbc8fe782cb86389dUL, 0x3fef4d5022fcd91dUL,
  0x3c8a6f4144a6c38dUL, 0x3fef463b88628cd6UL, 0x3c807a05b0e4047dUL, 0x3fef3f49917ddc96UL,
  0x3c968efde3a8a894UL, 0x3fef387a6e756238UL, 0x3c875e18f274487dUL, 0x3fef31ce4fb2a63fUL,
  0x3c80472b981fe7f2UL, 0x3fef2b4565e27cddUL, 0xbc96b87b3f71085eUL, 0x3fef24dfe1f56381UL,
  0x3c82f7e16d09ab31UL, 0x3fef1e9df51fdee1UL, 0xbc3d219b1a6fbffaUL, 0x3fef187fd0dad990UL,
  0x3c8b3782720c0ab4UL, 0x3fef1285a6e4030bUL, 0x3c6e149289cecb8fUL, 0x3fef0cafa93e2f56UL,
  0x3c834d754db0abb6UL, 0x3fef06fe0a31b715UL, 0x3c864201e2ac744cUL, 0x3fef0170fc4cd831UL,
  0x3c8fdd395dd3f84aUL, 0x3feefc08b26416ffUL, 0xbc86a3803b8e5b04UL, 0x3feef6c55f929ff1UL,
  0xbc924aedcc4b5068UL, 0x3feef1a7373aa9cbUL, 0xbc9907f81b512d8eUL, 0x3feeecae6d05d866UL,
  0xbc71d1e83e9436d2UL, 0x3feee7db34e59ff7UL, 0xbc991919b3ce1b15UL, 0x3feee32dc313a8e5UL,
  0x3c859f48a72a4c6dUL, 0x3feedea64c123422UL, 0xbc9312607a28698aUL, 0x3feeda4504ac801cUL,
  0xbc58a78f4817895bUL, 0x3feed60a21f72e2aUL, 0xbc7c2c9b67499a1bUL, 0x3feed1f5d950a897UL,
  0x3c4363ed60c2ac11UL, 0x3feece086061892dUL, 0x3c9666093b0664efUL, 0x3feeca41ed1d0057UL,
  0x3c6ecce1daa10379UL, 0x3feec6a2b5c13cd0UL, 0x3c93ff8e3f0f1230UL, 0x3feec32af0d7d3deUL,
  0x3c7690cebb7aafb0UL, 0x3feebfdad5362a27UL, 0x3c931dbdeb54e077UL, 0x3feebcb299fddd0dUL,
  0xbc8f94340071a38eUL, 0x3feeb9b2769d2ca7UL, 0xbc87deccdc93a349UL, 0x3feeb6daa2cf6642UL,
  0xbc78dec6bd0f385fUL, 0x3feeb42b569d4f82UL, 0xbc861246ec7b5cf6UL, 0x3feeb1a4ca5d920fUL,
  0x3c93350518fdd78eUL, 0x3feeaf4736b527daUL, 0x3c7b98b72f8a9b05UL, 0x3feead12d497c7fdUL,
  0x3c9063e1e21c5409UL, 0x3feeab07dd485429UL, 0x3c34c7855019c6eaUL, 0x3feea9268a5946b7UL,
  0x3c9432e62b64c035UL, 0x3feea76f15ad2148UL, 0xbc8ce44a6199769fUL, 0x3feea5e1b976dc09UL,
  0xbc8c33c53bef4da8UL, 0x3feea47eb03a5585UL, 0xbc845378892be9aeUL, 0x3feea34634ccc320UL,
  0xbc93cedd78565858UL, 0x3feea23882552225UL, 0x3c5710aa807e1964UL, 0x3feea155d44ca973UL,
  0xbc93b3efbf5e2228UL, 0x3feea09e667f3bcdUL, 0xbc6a12ad8734b982UL, 0x3feea012750bdabfUL,
  0xbc6367efb86da9eeUL, 0x3fee9fb23c651a2fUL, 0xbc80dc3d54e08851UL, 0x3fee9f7df9519484UL,
  0xbc781f647e5a3ecfUL, 0x3fee9f75e8ec5f74UL, 0xbc86ee4ac08b7db0UL, 0x3fee9f9a48a58174UL,
  0xbc8619321e55e68aUL, 0x3fee9feb564267c9UL, 0x3c909ccb5e09d4d3UL, 0x3feea0694fde5d3fUL,
  0xbc7b32dcb94da51dUL, 0x3feea11473eb0187UL, 0x3c94ecfd5467c06bUL, 0x3feea1ed0130c132UL,
  0x3c65ebe1abd66c55UL, 0x3feea2f336cf4e62UL, 0xbc88a1c52fb3cf42UL, 0x3feea427543e1a12UL,
  0xbc9369b6f13b3734UL, 0x3feea589994cce13UL, 0xbc805e843a19ff1eUL, 0x3feea71a4623c7adUL,
  0xbc94d450d872576eUL, 0x3feea8d99b4492edUL, 0x3c90ad675b0e8a00UL, 0x3feeaac7d98a6699UL,
  0x3c8db72fc1f0eab4UL, 0x3feeace5422aa0dbUL, 0xbc65b6609cc5e7ffUL, 0x3feeaf3216b5448cUL,
  0x3c7bf68359f35f44UL, 0x3feeb1ae99157736UL, 0xbc93091fa71e3d83UL, 0x3feeb45b0b91ffc6UL,
  0xbc5da9b88b6c1e29UL, 0x3feeb737b0cdc5e5UL, 0xbc6c23f97c90b959UL, 0x3feeba44cbc8520fUL,
  0xbc92434322f4f9aaUL, 0x3feebd829fde4e50UL, 0xbc85ca6cd7668e4bUL, 0x3feec0f170ca07baUL,
  0x3c71affc2b91ce27UL, 0x3feec49182a3f090UL, 0x3c6dd235e10a73bbUL, 0x3feec86319e32323UL,
  0xbc87c50422622263UL, 0x3feecc667b5de565UL, 0x3c8b1c86e3e231d5UL, 0x3feed09bec4a2d33UL,
  0xbc91bbd1d3bcbb15UL, 0x3feed503b23e255dUL, 0x3c90cc319cee31d2UL, 0x3feed99e1330b358UL,
  0x3c8469846e735ab3UL, 0x3feede6b5579fdbfUL, 0xbc82dfcd978e9db4UL, 0x3feee36bbfd3f37aUL,
  0x3c8c1a7792cb3387UL, 0x3feee89f995ad3adUL, 0xbc907b8f4ad1d9faUL, 0x3feeee07298db666UL,
  0xbc55c3d956dcaebaUL, 0x3feef3a2b84f15fbUL, 0xbc90a40e3da6f640UL, 0x3feef9728de5593aUL,
  0xbc68d6f438ad9334UL, 0x3feeff76f2fb5e47UL, 0xbc91eee26b588a35UL, 0x3fef05b030a1064aUL,
  0x3c74ffd70a5fddcdUL, 0x3fef0c1e904bc1d2UL, 0xbc91bdfbfa9298acUL, 0x3fef12c25bd71e09UL,
  0x3c736eae30af0cb3UL, 0x3fef199bdd85529cUL, 0x3c8ee3325c9ffd94UL, 0x3fef20ab5fffd07aUL,
  0x3c84e08fd10959acUL, 0x3fef27f12e57d14bUL, 0x3c63cdaf384e1a67UL, 0x3fef2f6d9406e7b5UL,
  0x3c676b2c6c921968UL, 0x3fef3720dcef9069UL, 0xbc808a1883ccb5d2UL, 0x3fef3f0b555dc3faUL,
  0xbc8fad5d3ffffa6fUL, 0x3fef472d4a07897cUL, 0xbc900dae3875a949UL, 0x3fef4f87080d89f2UL,
  0x3c74a385a63d07a7UL, 0x3fef5818dcfba487UL, 0xbc82919e2040220fUL, 0x3fef60e316c98398UL,
  0x3c8e5a50d5c192acUL, 0x3fef69e603db3285UL, 0x3c843a59ac016b4bUL, 0x3fef7321f301b460UL,
  0xbc82d52107b43e1fUL, 0x3fef7c97337b9b5fUL, 0xbc892ab93b470dc9UL, 0x3fef864614f5a129UL,
  0x3c74b604603a88d3UL, 0x3fef902ee78b3ff6UL, 0x3c83c5ec519d7271UL, 0x3fef9a51fbc74c83UL,
  0xbc8ff7128fd391f0UL, 0x3fefa4afa2a490daUL, 0xbc8dae98e223747dUL, 0x3fefaf482d8e67f1UL,
  0x3c8ec3bc41aa2008UL, 0x3fefba1bee615a27UL, 0x3c842b94c3a9eb32UL, 0x3fefc52b376bba97UL,
  0x3c8a64a931d185eeUL, 0x3fefd0765b6e4540UL, 0xbc8e37bae43be3edUL, 0x3fefdbfdad9cbe14UL,
  0x3c77893b4d91cd9dUL, 0x3fefe7c1819e90d8UL, 0x3c5305c14160cc89UL, 0x3feff3c22b8f71f1UL,
]

///|
let inv_ln2n : Double = 0x40671547652b82feUL.reinterpret_as_double()

///|
let pow_shift : Double = 0x4338000000000000UL.reinterpret_as_double()

///|
let neg_ln2_hi : Double = 0xbf762e42fefa0000UL.reinterpret_as_double()

///|
let neg_ln2_lo : Double = 0xbd0cf79abc9e3b3aUL.reinterpret_as_double()

///|
let pow_c2 : Double = 0x3fdffffffffffdbdUL.reinterpret_as_double()

///|
let pow_c3 : Double = 0x3fc555555555543cUL.reinterpret_as_double()

///|
let pow_c4 : Double = 0x3fa55555cf172b91UL.reinterpret_as_double()

///|
let pow_c5 : Double = 0x3f81111167a4d017UL.reinterpret_as_double()

///|
let pow_ln2h : Double = 0x3fe62e42fefa3800UL.reinterpret_as_double()

///|
let pow_ln2l : Double = 0x3d2ef35793c76730UL.reinterpret_as_double()

///|
let pow_a0 : Double = 0xbfe0000000000000UL.reinterpret_as_double()

///|
let pow_a1 : Double = 0xbfe5555555555560UL.reinterpret_as_double()

///|
let pow_a2 : Double = 0x3fe0000000000006UL.reinterpret_as_double()

///|
let pow_a3 : Double = 0x3fe999999959554eUL.reinterpret_as_double()

///|
let pow_a4 : Double = 0xbfe555555529a47aUL.reinterpret_as_double()

///|
let pow_a5 : Double = 0xbff2495b9b4845e9UL.reinterpret_as_double()

///|
let pow_a6 : Double = 0x3ff0002b8b263fc3UL.reinterpret_as_double()

///|
/// Split a finite non-zero double into `(sign, m, e)` with `2^52 <= m < 2^53`
/// and `|x| = m * 2^e`.
fn norm_f64(bits : UInt64) -> (Bool, UInt64, Int64) {
  let sign = bits >> 63 != 0UL
  let be = (bits >> 52) & 0x7FFUL
  let frac = bits & 0x000F_FFFF_FFFF_FFFFUL
  if be == 0UL {
    let lz = frac.clz() - 11
    (sign, frac << lz, -1074L - lz.to_int64())
  } else {
    (sign, frac | 0x0010_0000_0000_0000UL, be.reinterpret_as_int64() - 1075L)
  }
}

///|
/// Exact IEEE-754 binary64 fused multiply-add: `a * b + c` with a single
/// rounding (round-to-nearest-even), identical on both WasmGC and Native.
pub fn fma(a : Double, b : Double, c : Double) -> Double {
  let ua = a.reinterpret_as_uint64()
  let ub = b.reinterpret_as_uint64()
  let uc = c.reinterpret_as_uint64()
  let ea_raw = (ua >> 52) & 0x7FFUL
  let eb_raw = (ub >> 52) & 0x7FFUL
  let ec_raw = (uc >> 52) & 0x7FFUL
  if ea_raw == 0x7FFUL || eb_raw == 0x7FFUL {
    return a * b + c
  }
  if ec_raw == 0x7FFUL {
    return c
  }
  let sa = ua >> 63 != 0UL
  let sb = ub >> 63 != 0UL
  let sc = uc >> 63 != 0UL
  let sp = sa != sb
  if a == 0.0 || b == 0.0 {
    if c == 0.0 {
      return if sp && sc { -0.0 } else { 0.0 }
    }
    return c
  }
  if c == 0.0 {
    return a * b
  }
  let (_, ma, ea) = norm_f64(ua)
  let (_, mb, eb) = norm_f64(ub)
  let (_, mc, ec) = norm_f64(uc)
  // Exact 106-bit product normalized to 128-bit with bit 127 set:
  // P = (p_hi * 2^64 + p_lo) * 2^ep, bottom >= 22 bits of p_lo are zero.
  let (plo0, phi0) = umul128(ma, mb)
  let psh = phi0.clz()
  let p_hi = (phi0 << psh) | (plo0 >> (64 - psh))
  let p_lo = plo0 << psh
  let ep = ea + eb - psh.to_int64()
  // Normalize c to 128-bit with bit 127 set: C = (c_hi * 2^64) * 2^ez.
  let c_hi = mc << 11
  let c_lo = 0UL
  let ez = ec - 75L
  // Order magnitudes so (x_hi, x_lo, ex, sx) >= (y_hi, y_lo, ey, sy).
  let p_larger = ep > ez ||
    (ep == ez && (p_hi > c_hi || (p_hi == c_hi && p_lo >= c_lo)))
  let (x_hi, x_lo, ex0, sx, y_hi, y_lo, ey, sy) = if p_larger {
    (p_hi, p_lo, ep, sp, c_hi, c_lo, ez, sc)
  } else {
    (c_hi, c_lo, ez, sc, p_hi, p_lo, ep, sp)
  }
  let mut ex = ex0
  let shift = ex - ey
  // Right-shift (y_hi, y_lo) by `shift` into (s_hi, s_lo, s_sticky).
  let mut s_hi = 0UL
  let mut s_lo = 0UL
  let mut s_sticky = false
  if shift == 0L {
    s_hi = y_hi
    s_lo = y_lo
  } else if shift < 64L {
    let sh = shift.to_int()
    s_hi = y_hi >> sh
    s_lo = (y_hi << (64 - sh)) | (y_lo >> sh)
    s_sticky = y_lo << (64 - sh) != 0UL
  } else if shift == 64L {
    s_hi = 0UL
    s_lo = y_hi
    s_sticky = y_lo != 0UL
  } else if shift < 128L {
    let sh = (shift - 64L).to_int()
    s_hi = 0UL
    s_lo = y_hi >> sh
    s_sticky = y_hi << (64 - sh) != 0UL || y_lo != 0UL
  } else {
    s_hi = 0UL
    s_lo = 0UL
    s_sticky = true
  }
  let mut r_hi = 0UL
  let mut r_lo = 0UL
  let mut sticky = s_sticky
  if sx == sy {
    let lo_sum = x_lo + s_lo
    let c0 = if lo_sum < x_lo { 1UL } else { 0UL }
    let hi_sum = x_hi + s_hi
    let c1 = if hi_sum < x_hi { 1UL } else { 0UL }
    let hi_sum2 = hi_sum + c0
    let c2 = if hi_sum2 < hi_sum { 1UL } else { 0UL }
    let carry = c1 + c2
    if carry != 0UL {
      sticky = sticky || (lo_sum & 1UL) != 0UL
      r_lo = (hi_sum2 << 63) | (lo_sum >> 1)
      r_hi = 0x8000_0000_0000_0000UL | (hi_sum2 >> 1)
      ex += 1L
    } else {
      r_hi = hi_sum2
      r_lo = lo_sum
    }
  } else {
    // Subtract: when s_sticky is true, shift >= 22 (since both inputs have >= 22
    // trailing zeros), so the difference has MSB >= bit 126 and subtracting 1
    // with sticky = true preserves exact rounding.
    let borrow_in = if s_sticky { 1UL } else { 0UL }
    let b0 = if x_lo < s_lo { 1UL } else { 0UL }
    let d0 = x_lo - s_lo
    let b1 = if d0 < borrow_in { 1UL } else { 0UL }
    r_lo = d0 - borrow_in
    r_hi = x_hi - s_hi - (b0 + b1)
    if r_hi == 0UL && r_lo == 0UL && !sticky {
      // Exact cancellation in round-to-nearest-even always produces +0.0.
      return 0.0
    }
    if r_hi == 0UL {
      let lz = r_lo.clz()
      r_hi = r_lo << lz
      r_lo = 0UL
      ex -= 64L + lz.to_int64()
    } else {
      let lz = r_hi.clz()
      if lz != 0 {
        r_hi = (r_hi << lz) | (r_lo >> (64 - lz))
        r_lo = r_lo << lz
        ex -= lz.to_int64()
      }
    }
  }
  let res = round_scaled(r_hi, ex + 64L, r_lo != 0UL || sticky)
  if sx {
    -res
  } else {
    res
  }
}

///|
/// 0: not an integer, 1: odd, 2: even.
fn int_kind(y : Double) -> UInt32 {
  let bits = y.reinterpret_as_uint64()
  let e = (bits >> 52) & 0x7FFUL
  if e < 0x3FFUL {
    return 0U
  }
  if e > 0x3FFUL + 52UL {
    return 2U
  }
  let one = 1UL << (0x3FFUL + 52UL - e).to_int()
  if (bits & (one - 1UL)) != 0UL {
    return 0U
  }
  if (bits & one) != 0UL {
    return 1U
  }
  2U
}

///|
/// `Math.pow` and `**`.
pub fn pow(x : Double, y : Double) -> Double {
  if y == 2.0 {
    return x * x
  }
  let mut ix = x.reinterpret_as_uint64()
  let iy = y.reinterpret_as_uint64()
  let topx = ix >> 52
  let topy = (iy >> 52) & 0x7FFUL
  let mut negate = false
  if topx - 1UL >= 0x7FEUL || topy - 0x3BEUL >= 0x80UL {
    if y == 0.0 {
      return 1.0
    }
    if x.is_nan() || y.is_nan() {
      return nan
    }
    let ax = x.abs()
    if topy == 0x7FFUL {
      // Not C's answer: 1 to an infinite power is NaN here.
      if ax == 1.0 {
        return nan
      }
      return if (ax > 1.0) == (y > 0.0) { inf } else { 0.0 }
    }
    if ax == 0.0 || ax == inf {
      let r = if (ax == inf) == (y > 0.0) { inf } else { 0.0 }
      return if x.reinterpret_as_uint64() >> 63 != 0UL && int_kind(y) == 1U {
        -r
      } else {
        r
      }
    }
    if ix >> 63 != 0UL {
      let kind = int_kind(y)
      if kind == 0U {
        return nan
      }
      negate = kind == 1U
      ix = ix & 0x7FFF_FFFF_FFFF_FFFFUL
    }
    if topy - 0x3BEUL >= 0x80UL {
      let mut r = 1.0
      if ax != 1.0 && topy >= 0x3BEUL {
        r = if (ax > 1.0) == (y > 0.0) { inf } else { 0.0 }
      } else if ax != 1.0 {
        r = if ax > 1.0 { 1.0 + y } else { 1.0 - y }
      }
      return if negate { -r } else { r }
    }
    if ix >> 52 == 0UL {
      ix = (ax * 4503599627370496.0).reinterpret_as_uint64() - (52UL << 52)
    }
  }
  // log(x) as hi + lo.
  let tmp = ix - 0x3FE6_9555_0000_0000UL
  let i = (((tmp >> 45) & 127UL) * 3UL).to_int()
  let kd = (tmp.reinterpret_as_int64() >> 52).to_double()
  let z = (ix - (tmp & 0xFFF0_0000_0000_0000UL)).reinterpret_as_double()
  let r = fma(z, pow_log[i].reinterpret_as_double(), -1.0)
  let t1 = fma(kd, pow_ln2h, pow_log[i + 1].reinterpret_as_double())
  let lo1 = fma(kd, pow_ln2l, pow_log[i + 2].reinterpret_as_double())
  let t2 = t1 + r
  let lo2 = t1 - t2 + r
  let ar = pow_a0 * r
  let ar2 = r * ar
  let ar3 = r * ar2
  let hi1 = t2 + ar2
  let lo3 = fma(ar, r, -ar2)
  let lo4 = t2 - hi1 + ar2
  let p = fma(
    ar2,
    fma(fma(r, pow_a6, pow_a5), ar2, fma(pow_a4, r, pow_a3)),
    fma(pow_a2, r, pow_a1),
  )
  let lo = fma(ar3, p, lo1 + lo2 + lo3 + lo4)
  let hi = hi1 + lo
  let tail = hi1 - hi + lo
  // exp(y * (hi + tail))
  let eh = y * hi
  let el = fma(y, tail, fma(hi, y, -eh))
  let abstop = (eh.reinterpret_as_uint64() >> 52) & 0x7FFUL
  let mut special = false
  if abstop - 0x3C9UL >= 0x3FUL {
    if abstop < 0x3C9UL {
      return if negate { -(1.0 + eh) } else { 1.0 + eh }
    }
    if abstop >= 0x409UL {
      let big = if eh < 0.0 { 0.0 } else { inf }
      return if negate { -big } else { big }
    }
    special = true
  }
  let kshift = fma(eh, inv_ln2n, pow_shift)
  let ki = kshift.reinterpret_as_uint64()
  let k = kshift - pow_shift
  let s = fma(k, neg_ln2_lo, fma(k, neg_ln2_hi, eh)) + el
  let at = ((ki & 127UL) * 2UL).to_int()
  let mut sbits = pow_exp[at + 1] + (ki << 45)
  if negate {
    sbits = sbits ^ 0x8000_0000_0000_0000UL
  }
  let s2 = s * s
  let e = fma(
    fma(s, pow_c5, pow_c4),
    s2 * s2,
    fma(fma(pow_c3, s, pow_c2), s2, pow_exp[at].reinterpret_as_double() + s),
  )
  if special {
    return pow_special(e, sbits, ki)
  }
  let scale = sbits.reinterpret_as_double()
  fma(e, scale, scale)
}

///|
/// The result may overflow or be subnormal.
fn pow_special(tmp : Double, sbits : UInt64, ki : UInt64) -> Double {
  if (ki & 0x8000_0000UL) == 0UL {
    let scale = (sbits - (1009UL << 52)).reinterpret_as_double()
    return 5.486124068793689e303 * fma(scale, tmp, scale)
  }
  let b = sbits + (1022UL << 52)
  let scale = b.reinterpret_as_double()
  let mut y = fma(scale, tmp, scale)
  if y.abs() < 1.0 {
    let one = if y < 0.0 { -1.0 } else { 1.0 }
    let mut lo = fma(scale, tmp, scale - y)
    let hi = one + y
    lo = one - hi + y + lo
    y = hi + lo - one
    if y == 0.0 {
      y = (b & 0x8000_0000_0000_0000UL).reinterpret_as_double()
    }
  }
  2.2250738585072014e-308 * y
}
