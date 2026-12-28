// Token kinds and the names every parse starts with. The order matters, as the comments say.
// Ported from .upstream/blood-browser/pkg/engine/js/lexer_tables.blood.

// Kinds up to T_ARROW can't continue an expression, so parsers return early on them.

///|
const T_EOF : Int = 0

///|
const T_SEMI : Int = 1

///|
const T_COMMA : Int = 2

///|
const T_RPAREN : Int = 3

///|
const T_RBRACK : Int = 4

///|
const T_RBRACE : Int = 5

///|
const T_COLON : Int = 6

///|
const T_ARROW : Int = 7

///|
const T_ASSIGN : Int = 8

///|
const T_ADD_A : Int = 9

///|
const T_SUB_A : Int = 10

///|
const T_MUL_A : Int = 11

///|
const T_DIV_A : Int = 12

///|
const T_MOD_A : Int = 13

///|
const T_EXP_A : Int = 14

///|
const T_SHL_A : Int = 15

///|
const T_SHR_A : Int = 16

///|
const T_USHR_A : Int = 17

///|
const T_AND_A : Int = 18

///|
const T_OR_A : Int = 19

///|
const T_XOR_A : Int = 20

///|
const T_LAND_A : Int = 21

///|
const T_LOR_A : Int = 22

///|
const T_NULLISH_A : Int = 23

///|
const T_QUESTION : Int = 24

///|
const T_NULLISH : Int = 25

///|
const T_LOR : Int = 26

///|
const T_LAND : Int = 27

///|
const T_BOR : Int = 28

///|
const T_BXOR : Int = 29

///|
const T_BAND : Int = 30

///|
const T_EQ : Int = 31

///|
const T_NE : Int = 32

///|
const T_SEQ : Int = 33

///|
const T_SNE : Int = 34

///|
const T_LT : Int = 35

///|
const T_LE : Int = 36

///|
const T_GT : Int = 37

///|
const T_GE : Int = 38

///|
const T_SHL : Int = 39

///|
const T_SHR : Int = 40

///|
const T_USHR : Int = 41

///|
const T_ADD : Int = 42

///|
const T_SUB : Int = 43

///|
const T_MUL : Int = 44

///|
const T_DIV : Int = 45

///|
const T_MOD : Int = 46

///|
const T_EXP : Int = 47

///|
const T_LPAREN : Int = 48

///|
const T_LBRACK : Int = 49

///|
const T_LBRACE : Int = 50

///|
const T_DOT : Int = 51

///|
const T_OPTDOT : Int = 52

///|
const T_ELLIPSIS : Int = 53

///|
const T_NOT : Int = 54

///|
const T_TILDE : Int = 55

///|
const T_INC : Int = 56

///|
const T_DEC : Int = 57

///|
const T_BACKTICK : Int = 58

///|
const T_NUM : Int = 59

///|
const T_BIGINT : Int = 60

///|
const T_STR : Int = 61

///|
const T_PRIVATE : Int = 62

///|
const T_ESCKW : Int = 63

///|
const T_NAME : Int = 64

///|
/// A reserved word is T_KEYWORD plus its index into the seeded names.
const T_KEYWORD : Int = 72

///|
const K_BREAK : Int = 72

///|
const K_CASE : Int = 73

///|
const K_CATCH : Int = 74

///|
const K_CLASS : Int = 75

///|
const K_CONST : Int = 76

///|
const K_CONTINUE : Int = 77

///|
const K_DEBUGGER : Int = 78

///|
const K_DEFAULT : Int = 79

///|
const K_DELETE : Int = 80

///|
const K_DO : Int = 81

///|
const K_ELSE : Int = 82

///|
const K_ENUM : Int = 83

///|
const K_EXPORT : Int = 84

///|
const K_EXTENDS : Int = 85

///|
const K_FALSE : Int = 86

///|
const K_FINALLY : Int = 87

///|
const K_FOR : Int = 88

///|
const K_FUNCTION : Int = 89

///|
const K_IF : Int = 90

///|
const K_IMPORT : Int = 91

///|
const K_IN : Int = 92

///|
const K_NEW : Int = 94

///|
const K_NULL : Int = 95

///|
const K_RETURN : Int = 96

///|
const K_SUPER : Int = 97

///|
const K_SWITCH : Int = 98

///|
const K_THIS : Int = 99

///|
const K_THROW : Int = 100

///|
const K_TRUE : Int = 101

///|
const K_TRY : Int = 102

///|
const K_TYPEOF : Int = 103

///|
const K_VAR : Int = 104

///|
const K_VOID : Int = 105

///|
const K_WHILE : Int = 106

///|
const K_WITH : Int = 107

// Indexes into `strs` that every program has. Reserved words come first, then the words reserved
// only in some code.

///|
const N_RESERVED : UInt32 = 36U

///|
/// Names below this need a look before they can be an identifier.
const N_SPECIAL_END : UInt32 = 48U

///|
const N_DEFAULT : UInt32 = 7U

///|
const N_THIS : UInt32 = 27U

///|
const N_IMPLEMENTS : UInt32 = 36U

///|
const N_INTERFACE : UInt32 = 37U

///|
const N_LET : UInt32 = 38U

///|
const N_PRIVATE : UInt32 = 40U

///|
const N_PROTECTED : UInt32 = 41U

///|
const N_PUBLIC : UInt32 = 42U

///|
const N_STATIC : UInt32 = 43U

///|
const N_YIELD : UInt32 = 44U

///|
const N_AWAIT : UInt32 = 45U

///|
const N_EVAL : UInt32 = 46U

///|
const N_ARGUMENTS : UInt32 = 47U

///|
const N_ASYNC : UInt32 = 48U

///|
const N_OF : UInt32 = 49U

///|
const N_GET : UInt32 = 50U

///|
const N_SET : UInt32 = 51U

///|
const N_FROM : UInt32 = 52U

///|
const N_AS : UInt32 = 53U

///|
const N_USING : UInt32 = 54U

///|
const N_TARGET : UInt32 = 55U

///|
const N_META : UInt32 = 56U

///|
const N_CONSTRUCTOR : UInt32 = 57U

///|
const N_PROTOTYPE : UInt32 = 58U

///|
const N_PROTO : UInt32 = 59U

///|
const N_NEW_TARGET : UInt32 = 61U

///|
const N_CALLEE : UInt32 = 62U

///|
const N_DEFAULT_BINDING : UInt32 = 63U

///|
const N_USE_STRICT : UInt32 = 64U

///|
const N_PRIV_CONSTRUCTOR : UInt32 = 65U

///|
const N_SOURCE : UInt32 = 67U

///|
const N_DEFER : UInt32 = 68U

///|
/// The seeded names, one a line.
let seeds_bytes : Bytes = b"break\ncase\ncatch\nclass\nconst\ncontinue\ndebugger\ndefault\ndelete\ndo\nelse\nenum\nexport\nextends\nfalse\nfinally\nfor\nfunction\nif\nimport\nin\ninstanceof\nnew\nnull\nreturn\nsuper\nswitch\nthis\nthrow\ntrue\ntry\ntypeof\nvar\nvoid\nwhile\nwith\nimplements\ninterface\nlet\npackage\nprivate\nprotected\npublic\nstatic\nyield\nawait\neval\narguments\nasync\nof\nget\nset\nfrom\nas\nusing\ntarget\nmeta\nconstructor\nprototype\n__proto__\n\nnew.target\n%callee\n*default*\nuse strict\n#constructor\nundefined\nsource\ndefer\n"

///|
/// Binding power of a binary operator, by token kind; 0 for everything else.
let prec_table : ReadOnlyArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
  2, 3, 4, 5, 6, 7, 7, 7, 7, 8, 8, 8, 8, 9, 9, 9, 10, 10, 11, 11, 11, 12, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
]

///|
/// `Binary` as a number, for operators and their assignments.
let binary_table : ReadOnlyArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 0, 0, 0, 0,
  0, 0, 0, 10, 11, 9, 12, 13, 14, 15, 16, 17, 18, 19, 6, 7, 8, 0, 1, 2, 3, 4, 5,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 20, 21, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0,
]

///|
/// What a token starting with a byte is: 1 identifier, 2 digit, 3 space, 4 line end, 5 quote,
/// 6 beyond ASCII, 0 look closer, 16 and up a token of its own.
let class_table : ReadOnlyArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 4, 3, 3, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 3, 0, 5, 0, 1, 0, 0, 5, 64, 19, 0, 0, 18, 0, 0, 0, 2, 2, 2,
  2, 2, 2, 2, 2, 2, 2, 22, 17, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 65, 0, 20, 0, 1, 74, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 66, 0, 21,
  71, 0, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
  6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
  6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
  6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
  6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
]
