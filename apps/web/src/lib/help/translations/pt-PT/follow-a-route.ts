import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'follow-a-route',
	title: "Seguir uma rota",
	summary: "Escolha uma rota guardada, veja em que sentido segue e deixe o telemóvel mostrar e dizer cada curva e o que falta correr.",
	sections: [
		{
			heading: "Escolher uma rota e o sentido",
			blocks: [
				{ type: 'p', text: "Crie uma rota no site ou no telemóvel, ou importe um ficheiro. As rotas que adiciona no site chegam sozinhas ao telemóvel." },
				{
					type: 'steps',
					items: [
						"Abra a rota no telemóvel. No mapa, a seta verde é a partida, a bandeira vermelha é a meta e as setas na linha mostram o caminho. Um circuito tem uma só bandeira verde.",
						"Para ir no outro sentido, ative **Correr no sentido inverso**. A linha, as curvas e os marcadores mudam em conjunto, e a rota guardada fica como está.",
						"Toque em **Iniciar corrida**.",
					],
				},
				{ type: 'p', text: "Também pode começar na página da corrida: toque no botão **Sem rota** para ver as suas rotas e, em **Marcadas**, as rotas de outras pessoas que marcou. Depois de escolher uma rota, o botão mostra o nome dela." },
				{ type: 'note', tone: 'tip', text: "Vai para um local sem rede? Ative primeiro **Guardar para uso offline** na página da rota e espere até indicar que o mapa está guardado." },
			],
		},
		{
			heading: "O que o mapa lhe diz",
			blocks: [
				{
					type: 'list',
					items: [
						"A seta e a distância no canto superior esquerdo do mapa são a próxima curva. Uma segunda seta mais pequena indica que vem outra curva logo a seguir.",
						"A etiqueta no canto superior direito é o que falta da rota. Até chegar à rota, mostra a que distância ela está, e num circuito conta as voltas.",
						"Se a distância disser \"cerca de\", o sinal GPS está fraco e o telemóvel calcula-a a partir do que já correu.",
					],
				},
			],
		},
		{
			heading: "Curvas ditas em voz alta",
			blocks: [
				{ type: 'p', text: "Com **Instruções de voz curva a curva** ativado, o telemóvel diz cada curva com antecedência e a distância, e de novo quando lá chega. Duas curvas muito próximas são ditas juntas. Também diz quando a rota está concluída." },
			],
		},
		{
			heading: "Se sair da rota",
			blocks: [
				{ type: 'p', text: "Depois de entrar na rota, se se afastar mais de 40 metros, o telemóvel avisa e diz para que lado ela está. A seta no canto superior esquerdo aponta então o caminho de volta. Também avisa quando regressa à rota." },
			],
		},
		{
			heading: "Pontos que vieram num ficheiro",
			blocks: [
				{ type: 'p', text: "Os abastecimentos, cortes e outros pontos de um ficheiro GPX tornam-se **Marcadores do percurso** na rota importada. No sentido inverso, os cortes e objetivos contados a partir da partida são omitidos, porque pertencem ao outro sentido." },
			],
		},
		{
			heading: "Num relógio",
			blocks: [
				{
					type: 'list',
					items: [
						"Wear OS: marque a rota com **Marcar para mostrar no relógio** e escolha-a no relógio antes de começar.",
						"Apple Watch: abra a rota no iPhone, toque em **Partilhar** e depois em **Enviar para o Apple Watch**.",
					],
				},
				{ type: 'p', text: "O relógio mostra o que falta e vibra quando sai da rota. As setas e os avisos de curva só existem no telemóvel." },
			],
		},
	],
	sources: {
		"title": "6b71180eb02fa43c",
		"summary": "8caa006df588a693",
		"s0.heading": "6a1203de8a73c559",
		"s0.b0": "fad92261610415b3",
		"s0.b1.i0": "3100da946ff3ceb7",
		"s0.b1.i1": "313f3248d6322bc2",
		"s0.b1.i2": "016b0466691c988f",
		"s0.b2": "129fe0495723935b",
		"s0.b3": "538a0d7fde7e7dc9",
		"s1.heading": "f714e82b7b534003",
		"s1.b0.i0": "4455f53714b5201e",
		"s1.b0.i1": "bcd78b5ecb35d802",
		"s1.b0.i2": "7403b1505450b752",
		"s2.heading": "6e4420cc80c054b4",
		"s2.b0": "50d17738a82a88d5",
		"s3.heading": "b8852e7be544e5e4",
		"s3.b0": "93a02b57078631e1",
		"s4.heading": "d2e803ad7e9ec955",
		"s4.b0": "d6d1fd8f487a915d",
		"s5.heading": "29dbbb6fed3c33df",
		"s5.b0.i0": "247f929481664e86",
		"s5.b0.i1": "3e4ed1a5fc65df90",
		"s5.b1": "67e1201de1889513"
	},
};
