#pragma once

//M090 host shim: the two lines of nall/endian.hpp the SPC700 core needs
//(byte-order macro pair for the union Byte member declaration).
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
  #define order_lsb2(a,b)             b,a
  #define order_lsb3(a,b,c)         c,b,a
  #define order_lsb4(a,b,c,d)     d,c,b,a
#else
  #define order_lsb2(a,b)             a,b
  #define order_lsb3(a,b,c)           a,b,c
  #define order_lsb4(a,b,c,d)         a,b,c,d
#endif
