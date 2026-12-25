// -*-C++-*-
#ifndef _memchk_h_
# define _memchk_h_

// Replacements for IsBadReadPtr / IsBadWritePtr / IsBadStringPtr.
//
// The IsBad*Ptr functions are deprecated: they probe memory by actually
// touching it, which can consume stack guard pages and is not thread safe.
// These helpers only ask VirtualQuery about the page state and protection,
// so they never access the memory itself.
//
// They return non-zero if all of [P, P + SIZE) is committed and accessible.
// As with IsBad*Ptr, SIZE == 0 is always accepted.

# include <windows.h>

namespace memchk
{
  enum
    {
      readable_protect = (PAGE_READONLY | PAGE_READWRITE | PAGE_WRITECOPY
                          | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE
                          | PAGE_EXECUTE_WRITECOPY),
      writable_protect = (PAGE_READWRITE | PAGE_WRITECOPY
                          | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY),
    };

  inline int
  accessible_p (const void *p, size_t size, DWORD protect_mask)
    {
      if (!size)
        return 1;
      const char *b = static_cast <const char *> (p);
      if (!b)
        return 0;
      const char *const e = b + size;
      if (e < b)
        return 0;
      while (b < e)
        {
          MEMORY_BASIC_INFORMATION mbi;
          if (!VirtualQuery (b, &mbi, sizeof mbi)
              || mbi.State != MEM_COMMIT
              || mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)
              || !(mbi.Protect & protect_mask))
            return 0;
          b = static_cast <const char *> (mbi.BaseAddress) + mbi.RegionSize;
        }
      return 1;
    }
}

inline int
readable_memory_p (const void *p, size_t size)
{
  return memchk::accessible_p (p, size, memchk::readable_protect);
}

inline int
writable_memory_p (const void *p, size_t size)
{
  return memchk::accessible_p (p, size, memchk::writable_protect);
}

#endif /* _memchk_h_ */
